# ============================================================================
# DESKTOP SYSTEM CONFIGURATION - Opt-in for Graphical Hosts
# ============================================================================
#
# System-level services needed for a desktop environment.
# Import this in host configs that need a GUI (not on headless servers).
#
# Provides:
#   - 1Password GUI with polkit integration
#   - Hyprland compositor (system-level: portals, fonts, packages)
#   - greetd login manager with tuigreet
#   - gnome-keyring Secret Service (Noctalia clipboard persistence, app tokens)
#   - Podman container runtime
#   - Desktop user groups (video, audio, pipewire)
#
# ============================================================================

{ user, ... }:

{
  imports = [
    ../../modules/nixos/1password-gui.nix # GUI + polkit
    ../../modules/nixos/hyprland.nix # Desktop compositor
    ../../modules/nixos/greetd.nix # Login manager
    ../../modules/nixos/keyd.nix # Caps Lock → Hyper key
    ../../modules/nixos/gnome-keyring.nix # Secret Service (Noctalia clipboard persistence, tokens)
    ../../modules/nixos/podman.nix # Container runtime
    ../../modules/nixos/cachix-noctalia.nix # Noctalia prebuilt binary cache
  ];

  # PipeWire audio stack
  # rtkit: Real-time scheduling for audio (prevents glitches)
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true; # PulseAudio compatibility layer
  };

  # GVfs: Trash, mounted volumes and remote folders (sftp://, smb://, WebDAV).
  # Luciole (and any GIO app) refuses those locations without the daemons; the
  # package alone does not enable them. D-Bus-activated, nothing idle-resident.
  services.gvfs.enable = true;

  # UPower battery daemon
  # Required for Noctalia's battery indicator. Enabling the service installs
  # the package and auto-starts the daemon (no separate package needed).
  services.upower.enable = true;

  # Desktop-specific user groups
  # video: screen brightness control (backlight device access)
  # audio: direct audio device access
  # pipewire: system-wide PipeWire audio access
  users.users.${user.name}.extraGroups = [
    "video"
    "audio"
    "pipewire"
    "keyd"
  ];
}
