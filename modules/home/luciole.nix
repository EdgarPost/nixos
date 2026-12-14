# ============================================================================
# LUCIOLE - File manager (Noctalia project)
# ============================================================================
#
# The upstream flake ships its own Home Manager module, so this file only
# imports it and flips the switch. No `settings` are set: that would own
# ~/.config/luciole/config.toml as a read-only declarative base, while the
# app's own Settings GUI writes ~/.local/state/luciole/settings.toml (same
# GUI-wins-last split as Noctalia itself).
#
# Trash and remote locations (sftp://, smb://) need `services.gvfs.enable`,
# set in hosts/common/desktop.nix. Open/Save dialogs for other applications
# are wired in modules/nixos/hyprland.nix via xdg.portal.
#
# Docs: https://docs.noctalia.dev/luciole/
#
# ============================================================================

{ inputs, ... }:

{
  imports = [ inputs.luciole.homeModules.default ];

  programs.luciole.enable = true;
}
