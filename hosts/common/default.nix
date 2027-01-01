# ============================================================================
# COMMON HOST CONFIGURATION - Shared Across All Machines
# ============================================================================
#
# WHAT IS A NIXOS MODULE?
# A module is a function that takes arguments and returns configuration.
# The function signature below is the standard NixOS module pattern:
#
#   { config, pkgs, lib, ... }:
#
# Available arguments (provided automatically by NixOS):
#   config - The full merged configuration (read other module's settings)
#   pkgs   - The nixpkgs package set (all 100k+ packages)
#   lib    - Utility functions (lists, strings, attrsets, conditionals)
#   ...    - Catches additional args (like our custom `inputs`, `user`)
#
# MODULE MERGING:
# NixOS merges all modules recursively. If two modules set the same option:
#   - Lists are concatenated
#   - Attrsets are merged (nested)
#   - Scalars conflict (error) unless one uses lib.mkForce or lib.mkDefault
#
# ============================================================================

{
  config,
  pkgs,
  lib,
  inputs,
  user,
  ...
}:

let
  # Dev TLS CA for the local Caddy stacks (see the Caddy section below). Caddy's
  # own `local_certs` CA is generated at runtime in its data dir, outside the
  # store, so a pure flake build cannot trust it. Build the CA here instead and
  # hand Caddy this root + intermediate via its `pki` app.
  devCaddyCa =
    pkgs.runCommand "caddy-dev-ca" { nativeBuildInputs = [ pkgs.openssl ]; }
      ''
        export HOME=$PWD
        mkdir -p $out
        openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes \
          -keyout $out/root.key -out $out/root.crt -days 3650 \
          -subj "/CN=Caddy Dev Root CA" \
          -addext "basicConstraints=critical,CA:true,pathlen:1" \
          -addext "keyUsage=critical,keyCertSign,cRLSign"
        openssl req -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes \
          -keyout $out/intermediate.key -out intermediate.csr \
          -subj "/CN=Caddy Dev Intermediate CA"
        printf 'basicConstraints=critical,CA:true,pathlen:0\nkeyUsage=critical,keyCertSign,cRLSign\n' > intermediate.ext
        openssl x509 -req -in intermediate.csr -CA $out/root.crt -CAkey $out/root.key \
          -CAcreateserial -out $out/intermediate.crt -days 3285 -extfile intermediate.ext
        rm -f $out/root.srl
        # Self-check: the intermediate must verify against the root.
        openssl verify -CAfile $out/root.crt $out/intermediate.crt
      '';
in

{
  # IMPORTS - Include other modules
  # Paths are relative to this file. Each import adds its config to the merge.
  imports = [
    ./users.nix # User account definitions
    ../../modules/nixos/bitwarden.nix # Password manager SSH agent (Vaultwarden server)
    ../../modules/nixos/tailscale.nix # Mesh VPN
    ../../modules/nixos/syncthing.nix # File sync (Code folder on all hosts)
    ../../modules/nixos/printing.nix # CUPS + network printer discovery (Canon)
    ../../modules/nixos/yubikey.nix # YubiKey base support (udev rules + tooling)
  ];

  # Syncthing - Code folder sync on all hosts (PARA folders per-host)
  services.syncthing.enable = true;

  # ==========================================================================
  # NIX DAEMON SETTINGS
  # ==========================================================================
  # The Nix daemon handles all package operations. These settings affect
  # how packages are built, stored, and garbage collected.

  nix = {
    settings = {
      # Enable modern Nix features (required for flakes)
      # "nix-command" = new CLI syntax (nix build vs nix-build)
      # "flakes" = the flake system we're using
      experimental-features = [
        "nix-command"
        "flakes"
      ];

      # Deduplicate store paths via hard links (saves disk space)
      # /nix/store contains all packages; many share identical files
      auto-optimise-store = true;

      # Don't warn when building with uncommitted changes
      # Useful during development, disable for production purity
      warn-dirty = false;

      # Increase download buffer to avoid throttling on large fetches
      download-buffer-size = 268435456; # 256 MiB
    };

    # GARBAGE COLLECTION - Reclaim disk space
    # The Nix store never deletes packages unless told to, allowing
    # rollback to any previous generation. GC removes unreferenced packages.
    gc = {
      automatic = true;
      dates = "daily"; # Run daily (lightweight operation)
      options = "--delete-older-than 14d"; # Delete generations older than 14 days
    };
  };

  # Allow proprietary packages (drivers, some apps)
  # NixOS is FOSS by default; this enables packages with non-free licenses
  nixpkgs.config.allowUnfree = true;

  # ==========================================================================
  # SYSTEM SETTINGS
  # ==========================================================================

  time.timeZone = "Europe/Amsterdam";
  i18n.defaultLocale = "en_US.UTF-8";

  # NetworkManager: The standard Linux network configuration tool
  # Provides nmcli, nmtui, and integrates with desktop applets
  networking.networkmanager.enable = true;

  # Use systemd-resolved for DNS so Tailscale MagicDNS and
  # NetworkManager can coexist via split DNS
  services.resolved = {
    enable = true;
    settings.Resolve.FallbackDNS = [
      "1.1.1.1"
      "8.8.8.8"
    ];
  };
  networking.networkmanager.dns = "systemd-resolved";

  # Explicit firewall enable (NixOS default, but explicit is better)
  networking.firewall.enable = true;

  # Expo/Metro bundler (8081), so a phone on the LAN can load the dev build.
  # Over Tailscale this is not needed: tailscale0 is trusted.
  networking.firewall.allowedTCPPorts = [ 8081 ];

  # ==========================================================================
  # SYSTEM PACKAGES
  # ==========================================================================
  # Packages installed system-wide (available to all users).
  # Unlike traditional distros, these don't pollute the global namespace:
  #   - Installed in /nix/store/<hash>-<name>/
  #   - Symlinked into /run/current-system/sw/bin/
  #   - Can't conflict with user packages or each other
  #
  # SYNTAX: `with pkgs;` brings all package names into scope
  # Without it: [ pkgs.git pkgs.vim pkgs.curl ... ]
  # With it:    [ git vim curl ... ]

  environment.systemPackages = with pkgs; [
    git # Version control (also needed for flake operations)
    vim # Fallback editor (neovim is user-level)
    curl # HTTP client
    wget # File downloader
    htop # Process viewer
    tree # Directory tree
    ripgrep # Fast grep (rg)
    fd # Fast find
    nvd # Nix version diff (compare system closures before switching)

    # Spell checking
    hunspell
    hunspellDicts.nl_NL
    hunspellDicts.en_US
  ];

  # ==========================================================================
  # SERVICES
  # ==========================================================================
  # NixOS manages system services declaratively. Instead of:
  #   systemctl enable sshd && systemctl start sshd
  # You declare intent; NixOS handles the rest (and removes on disable).

  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = false; # SSH keys only (more secure)
      PermitRootLogin = "no"; # Force normal user + sudo
    };
  };

  # Fail2ban: Protect SSH from brute force attacks
  services.fail2ban = {
    enable = true;
    maxretry = 5;
    bantime = "1h";
  };

  # ==========================================================================
  # SECURITY
  # ==========================================================================

  # Require password for sudo (wheel group can sudo, but must authenticate)
  security.sudo.wheelNeedsPassword = true;
  # Share sudo credential across all terminal sessions for the same user
  # (default is per-TTY, requiring re-auth in each new terminal)
  security.sudo.extraConfig = ''
    Defaults timestamp_type=global
  '';

  # ==========================================================================
  # LOCAL HTTPS DEV STACK (Caddy)
  # ==========================================================================
  # The dev stack runs Caddy as `edgar` and binds :443/:80. The kernel default
  # (1024) forbids unprivileged users from binding below that, so lower it.
  boot.kernel.sysctl."net.ipv4.ip_unprivileged_port_start" = 80;

  # The dev Caddyfile (`dev/Caddyfile`) points its `pki` app at this root +
  # intermediate, so Caddy signs with a CA that Nix owns. `${devCaddyCa}/root.crt`
  # is a store path, so the build stays pure; browsers and Node then accept the
  # dev certificates without `caddy trust`.
  environment.etc."caddy-dev-ca".source = devCaddyCa;
  security.pki.certificateFiles = [ "${devCaddyCa}/root.crt" ];

  # ==========================================================================
  # COMPATIBILITY
  # ==========================================================================

  # nix-ld: Run dynamically linked executables (uv, npm global tools, etc.)
  # NixOS can't run standard Linux binaries by default - this provides the
  # dynamic linker and common libraries they expect.
  programs.nix-ld.enable = true;

  # npm global prefix: nodejs from the user profile defaults to a /nix/store
  # path which is read-only, so `npm install -g` (used by pi-coding-agent to
  # auto-install pi-subagents) fails. Point it at a writable home dir and add
  # the resulting bin to PATH.
  environment.sessionVariables = {
    NPM_CONFIG_PREFIX = "$HOME/.local/share/npm-global";
    PATH = [
      "$HOME/.local/share/npm-global/bin"
      "$PATH"
    ];
  };

}
