# ============================================================================
# GITHUB CLI - gh with Bitwarden Integration
# ============================================================================
#
# WHAT IS GITHUB CLI?
# Official CLI for GitHub:
#   - Create/view/merge pull requests
#   - Create/view issues
#   - Clone repositories
#   - View workflow runs
#   - And more
#
# AUTHENTICATION WITH BITWARDEN:
# Your GitHub Personal Access Token is stored in the Vaultwarden vault and read via
# the `bw` CLI at runtime.
#
# SETUP:
#   1. Create a Personal Access Token in GitHub:
#      Settings → Developer settings → Personal access tokens → Tokens (classic)
#      Or use fine-grained tokens for specific repo access
#
#   2. Create an item named "GitHub" with a custom field:
#      - token: ghp_xxxxxxxxxxxx (your personal access token)
#
#   3. Run: gh-login
#      This reads the token from Bitwarden and sets GH_TOKEN
#
# USAGE:
#   gh-login              # Authenticate (sets GH_TOKEN for current shell)
#   gh auth status        # Verify authentication
#   gh pr list            # List pull requests
#   gh pr create          # Create a pull request
#   gh issue list         # List issues
#
# ============================================================================

{ pkgs, ... }:

{
  home.packages = with pkgs; [
    gh               # GitHub CLI
  ];

  programs.fish = {
    interactiveShellInit = ''
      function gh-login --description "Load GitHub token from Bitwarden"
          set -l item "GitHub"
          set -l jq ${pkgs.jq}/bin/jq

          # Prompts go to stderr, so --raw captures only the session key.
          set -l session (bw unlock --raw)
          or begin; echo "bw unlock failed"; return 1; end

          echo "Loading GitHub token from Bitwarden..."

          set -l json (bw get item "$item" --session "$session")
          or begin; echo "Failed to read item $item from Bitwarden"; return 1; end

          set -l token (echo "$json" | $jq -r '.fields[]?|select(.name=="token").value')
          test -n "$token"; or begin; echo "token missing from Bitwarden item $item"; return 1; end

          set -gx GH_TOKEN "$token"

          echo "GitHub CLI authenticated"
          gh auth status
      end

       function gh-logout --description "Clear GitHub token from environment"
           set -e GH_TOKEN
           echo "GitHub token cleared"
       end

     '';
  };
}
