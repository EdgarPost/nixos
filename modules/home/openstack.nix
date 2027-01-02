# ============================================================================
# OPENSTACK - Cloud CLI Tools with Bitwarden Integration
# ============================================================================
#
# WHAT IS OPENSTACK CLIENT?
# CLI for interacting with OpenStack clouds:
#   - Authentication (tokens, application credentials)
#   - Project/tenant management
#   - VM, network, storage operations
#
# AUTHENTICATION WITH BITWARDEN:
# Credentials are stored in the Vaultwarden vault and read via the official `bw`
# CLI at runtime. Server URL and account live in ~/.config/Bitwarden CLI, not here.
#
# SETUP:
#   1. Create Application Credentials in Leafcloud Horizon:
#      Identity → Application Credentials → Create Application Credential
#
#   2. Create an item named "OpenStack-Leafcloud" with custom fields:
#      - auth_url: https://create.leaf.cloud:5000
#      - application_credential_id: (from step 1)
#      - application_credential_secret: (from step 1)
#      - region_name: europe-nl (optional)
#
#   3. Log this machine in once: `bw login` (prompts for server URL, email,
#      master password). Re-run `bw sync` after rotating the credential.
#
#   4. Run: os-login
#      This unlocks the vault and sets OS_* environment variables
#
# USAGE:
#   os-login                  # Authenticate (sets env vars for current shell)
#   os token issue            # Verify authentication works
#   os server list            # List VMs
#   os project list           # List projects
#
# ============================================================================

{ pkgs, ... }:

{
  home.packages = with pkgs; [
    openstackclient  # Full OpenStack CLI (`openstack` command)
    bitwarden-cli    # Official Bitwarden CLI (`bw`)
  ];

  programs.fish = {
    # Shell alias for quick access
    shellAliases.os = "openstack";

    # Fish function to load OpenStack credentials from Bitwarden
    interactiveShellInit = ''
      function os-login --description "Load OpenStack credentials from Bitwarden"
          set -l item "OpenStack-Leafcloud"
          set -l jq ${pkgs.jq}/bin/jq

          # Prompts go to stderr, so --raw captures only the session key.
          # Tries desktop-app unlock first, then the master password.
          set -l session (bw unlock --raw)
          or begin; echo "bw unlock failed"; return 1; end

          echo "Loading OpenStack credentials from Bitwarden..."

          set -l json (bw get item "$item" --session "$session")
          or begin; echo "Failed to read item $item from Bitwarden"; return 1; end

          set -l auth_url (echo "$json" | $jq -r '.fields[]?|select(.name=="auth_url").value')
          set -l credential_id (echo "$json" | $jq -r '.fields[]?|select(.name=="application_credential_id").value')
          set -l credential_secret (echo "$json" | $jq -r '.fields[]?|select(.name=="application_credential_secret").value')
          set -l region (echo "$json" | $jq -r '.fields[]?|select(.name=="region_name").value')

          test -n "$auth_url"; or begin; echo "auth_url missing from Bitwarden item $item"; return 1; end
          test -n "$credential_id"; or begin; echo "application_credential_id missing from Bitwarden item $item"; return 1; end
          test -n "$credential_secret"; or begin; echo "application_credential_secret missing from Bitwarden item $item"; return 1; end

          set -gx OS_AUTH_URL "$auth_url"
          set -gx OS_REGION_NAME (test -n "$region"; and echo "$region"; or echo "europe-nl")

          # Application credential authentication (more secure than password)
          set -gx OS_AUTH_TYPE v3applicationcredential
          set -gx OS_APPLICATION_CREDENTIAL_ID "$credential_id"
          set -gx OS_APPLICATION_CREDENTIAL_SECRET "$credential_secret"

          # OpenStack identity API version
          set -gx OS_IDENTITY_API_VERSION 3
          set -gx OS_INTERFACE public

          echo "OpenStack environment configured (Leafcloud @ $OS_REGION_NAME)"
      end

      function os-logout --description "Clear OpenStack credentials from environment"
          set -e OS_AUTH_URL
          set -e OS_AUTH_TYPE
          set -e OS_APPLICATION_CREDENTIAL_ID
          set -e OS_APPLICATION_CREDENTIAL_SECRET
          set -e OS_REGION_NAME
          set -e OS_IDENTITY_API_VERSION
          set -e OS_INTERFACE
          echo "OpenStack credentials cleared"
      end
    '';
  };
}
