# ============================================================================
# DESKTOP PROFILE - GUI/Wayland Environment
# ============================================================================
#
# Everything needed for a graphical desktop:
#   - Hyprland window manager + keybindings
#   - Ghostty terminal emulator
#   - Noctalia desktop shell (bar, notifications, launcher, dock, control center,
#     clipboard, screenshots, media, volume/brightness, lock screen)
#   - Audio profile switching (headset, meeting, mobile, analog)
#   - Tmux project picker (Super+P)
#   - MonoLisa font, macOS cursor theme
#   - Desktop apps: Zen Browser, Signal, Slack, zoom-us, Teams, Postman, Figma, Morgen, Obsidian
#
# This profile is independent - it does not import other profiles.
#
# ============================================================================

{
  pkgs,
  lib,
  inputs,
  ...
}:

let
  # Shared font configuration - used by terminal, noctalia, etc.
  font = {
    family = "MonoLisa";
    size = 14;
  };
in
{
  # Make font available to all imported modules
  _module.args.font = font;

  imports = [
    ../modules/home/hyprland.nix # Window manager + keybindings
    ../modules/home/ghostty.nix # Terminal emulator
    ../modules/home/audio.nix # Audio profile switching
    ../modules/home/roon-client.nix # Roon GUI via Wine (x86_64 only)
    ../modules/home/luciole.nix # File manager + Open/Save dialogs
  ];

  # ==========================================================================
  # MEDIA VIEWERS
  # ==========================================================================
  # Zathura: pkgs.zathura ships the mupdf, djvu, ps and comic-book plugins
  # already (libpdf-mupdf.so), so PDF rendering is mupdf's, not poppler's.
  programs.zathura.enable = true;
  catppuccin.zathura.enable = true; # appends `include` of the mocha theme

  # mpv: hwdec defaults to "no", which decodes 4K on the CPU. auto-safe uses
  # VA-API/VDPAU when the GPU supports the codec and falls back to software.
  # catppuccin.mpv merges its `include` into this same config attrset.
  programs.mpv = {
    enable = true;
    config.hwdec = "auto-safe";
  };
  catppuccin.mpv.enable = true;

  # ==========================================================================
  # DESKTOP PACKAGES
  # ==========================================================================
  # GUI applications and Wayland utilities
  #
  # SYNTAX PATTERNS:
  #   `inputs.flake.packages.${system}.name` - Package from a flake input
  #   `lib.optionals condition [ list ]` - Conditional list items
  #   `stdenv.hostPlatform.system` - Current architecture string
  home.packages =
    with pkgs;
    [
      impala # WiFi management TUI
      herdr-desktop # Terminal/agent desktop app (the `herdr` TUI in dev.nix is separate)
      herdr-core # Runtime the Herdr phone app connects to over SSH (`hc`)
      bitwarden-desktop # Password manager (Vaultwarden client; SSH agent later)
      signal-desktop # Encrypted messaging
      libreoffice # Office suite (Word/Excel/PowerPoint)
      obsidian # Note-taking and knowledge base
      handy # Offline speech-to-text (whisper) dictation
      datagrip # Database IDE (JetBrains, unfree — requires JetBrains license)

      # Browser from flake input
      # ${stdenv.hostPlatform.system} resolves to "x86_64-linux" or "aarch64-linux"
      inputs.zen-browser.packages.${stdenv.hostPlatform.system}.default

      # Hermes Desktop (Electron client; the agent itself runs on the VPS)
      inputs.hermes-agent.packages.${stdenv.hostPlatform.system}.desktop
    ]
    ++ lib.optionals (stdenv.hostPlatform.system == "x86_64-linux") [
      figma-linux # Unofficial Figma desktop client
      # Morgen: use bundled Electron — system Electron 41 causes GPU/window issues
      (morgen.overrideAttrs (old: {
        installPhase = old.installPhase + ''
                    rm $out/bin/morgen
                    cat > $out/bin/morgen <<EOF
          #!/bin/sh
          exec $out/opt/Morgen/morgen \''${NIXOS_OZONE_WL:+\''${WAYLAND_DISPLAY:+--ozone-platform-hint=auto --enable-features=WaylandWindowDecorations,WebRTCPipeWireCapturer --enable-wayland-ime=true}} "\$@"
          EOF
                    chmod +x $out/bin/morgen
        '';
      }))
      slack # Only available for x86_64 (no aarch64 build)
      pkgs.zoom-us # Video conferencing (official Zoom client)
      teams-for-linux # Microsoft Teams client (community Electron wrapper)
      postman # API testing and development tool
      # davinci-resolve-studio # Professional video editor (requires manual installer, see below)
    ];

  # ==========================================================================
  # MICROSOFT TEAMS CONFIGURATION
  # ==========================================================================
  # Spoof user agent to get full functionality (Microsoft limits Linux clients)
  xdg.configFile."teams-for-linux/config.json".text = builtins.toJSON {
    chromeUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36 Edg/131.0.0.0";
    screenSharing = {
      thumbnail = {
        enabled = true;
        alwaysOnTop = true;
      };
    };
    notificationMethod = "electron";
    defaultNotificationUrgency = "normal";
  };

  # Deliberately leave x-scheme-handler/msteams unregistered. Registering
  # teams-for-linux as its default handler makes the browser hand every
  # msteams:// meeting redirect to the app, which auto-opens and joins the
  # meeting. Unset means meeting links stay in the browser (web Teams).
  xdg.mimeApps = {
    enable = true;
    # Without this, application/pdf falls through to the first desktop file
    # that claims it (LibreOffice Draw) rather than to a reader.
    defaultApplications = {
      "application/pdf" = "org.pwmt.zathura-pdf-mupdf.desktop";
    };
  };

  # ==========================================================================
  # CURSOR THEME
  # ==========================================================================
  # Consistent cursor across all applications (X11, Wayland, GTK, Qt)
  home.pointerCursor = {
    enable = true;
    name = "macOS";
    package = pkgs.apple-cursor; # macOS-style cursor for Linux
    size = 24;
    gtk.enable = true; # Apply to GTK applications too
  };

  # ==========================================================================
  # FONT INSTALLATION
  # ==========================================================================
  # MonoLisa: proprietary font, synced via Syncthing to ~/Resources
  home.activation.installMonoLisa = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    FONT_SRC="$HOME/Resources/Fonts/MonoLisa-Plus-stable/ttf"
    FONT_DST="$HOME/.local/share/fonts/MonoLisa"
    if [ -d "$FONT_SRC" ]; then
      mkdir -p "$FONT_DST"
      cp -u "$FONT_SRC"/*.ttf "$FONT_DST/"
      ${pkgs.fontconfig}/bin/fc-cache -f "$FONT_DST"
    fi
  '';
}
