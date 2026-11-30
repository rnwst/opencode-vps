{
  defaultModel = {
    providerID = "openai";
    modelID = "gpt-6-astra";
  };
  # This file contains the public, installation-specific values a new operator
  # should replace when reusing the repository.
  hostName = "opencode";
  publicHostName = "opencode.example.com";

  # Unix accounts have homes at /home/<name>. Agent commits use the admin as
  # author in manual workspaces and the bot in .tasks; the committer is the bot.
  # Git identities are independent of ownership and the GitHub token's account.
  accounts = {
    admin = {
      name = "opencode-admin";
      git = {
        name = "REPLACE-ME";
        email = "REPLACE-ME@example.com";
      };
    };
    bot = {
      name = "opencode-bot";
      git = {
        name = "REPLACE-ME";
        email = "REPLACE-ME@example.com";
      };
    };
  };

  # GitHub login to request as reviewer, not the bridge's authorization identity.
  githubReviewer = "REPLACE-ME";

  # Set this to the stable identifier observed during the target preflight.
  # Leaving the sentinel in place makes disko fail rather than guessing a disk.
  diskDevice = "/dev/disk/by-id/REPLACE-ME";

  # Create the tunnel before deployment, then place its UUID here. Cloudflared
  # remains disabled while this is null.
  cloudflareTunnelId = null;

  operatorKeys = [ ];

  opencodePort = 4096;
  workspacesRoot = "/srv/opencode/workspaces";
  workspacesTmpRoot = "/srv/opencode/workspace-tmp";

  githubActionsProxy = {
    # Add a dedicated public key below, then enable and rebuild the VPS.
    enable = false;
    authorizedKeys = [ ];
    allowedDomains = [
      "example.com"
      "*.example.com"
    ];
  };

  githubBridge = {
    enable = true;
    dryRun = false;
    agent = "build";
    model = {
      providerID = "openai";
      modelID = "gpt-6-astra";
    };
    maxConcurrentTasks = 4;
    minimumFreePercent = 15;
    retentionDays = 30;
    canonicalRoot = "/var/lib/opencode-task-bases";
    stateRoot = "/var/lib/opencode-github-bridge";
  };

  secrets = {
    directory = "/var/lib/opencode-secrets";
    cloudflareCredentials = "/var/lib/opencode-secrets/cloudflared.json";
    serverPassword = "/var/lib/opencode-secrets/server-password";
    githubToken = "/var/lib/opencode-secrets/github-token";
    githubControllerId = "/var/lib/opencode-secrets/github-controller-id";
  };
}
