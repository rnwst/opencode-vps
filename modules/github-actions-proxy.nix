{
  lib,
  pkgs,
  settings,
  ...
}:
let
  cfg = settings.githubActionsProxy;
  # Match the requested wildcard semantics: *.example.com excludes the apex.
  domainPattern =
    domain:
    let
      wildcard = lib.hasPrefix "*." domain;
      name = lib.toLower (lib.removePrefix "*." domain);
    in
    "^${lib.optionalString wildcard "([^.]+\\.)+"}${lib.escapeRegex name}$";
in
{
  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.authorizedKeys != [ ];
        message = "githubActionsProxy.authorizedKeys must contain a dedicated SSH public key.";
      }
      {
        assertion =
          cfg.allowedDomains != [ ]
          && lib.all (
            domain: builtins.match "(\\*\\.)?[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)+" domain != null
          ) cfg.allowedDomains;
        message = "githubActionsProxy.allowedDomains must contain DNS names with optional leading *. wildcards.";
      }
    ];

    users.groups.github-actions-proxy = { };
    users.users.github-actions-proxy = {
      isSystemUser = true;
      group = "github-actions-proxy";
      description = "GitHub Actions forwarding-only proxy account";
      shell = "${pkgs.shadow}/bin/nologin";
      openssh.authorizedKeys.keys = map (
        key: ''restrict,port-forwarding,permitopen="127.0.0.1:3128" ${key}''
      ) cfg.authorizedKeys;
    };

    services.openssh = {
      settings.AllowUsers = [ "github-actions-proxy" ];
      extraConfig = ''
        Match User github-actions-proxy
            AuthenticationMethods publickey
            PasswordAuthentication no
            KbdInteractiveAuthentication no
            AuthorizedKeysFile /etc/ssh/authorized_keys.d/%u
            AllowTcpForwarding local
            PermitOpen 127.0.0.1:3128
            PermitListen none
            AllowStreamLocalForwarding no
            MaxSessions 0
            PermitTTY no
            AllowAgentForwarding no
            X11Forwarding no
            PermitTunnel no
            PermitUserRC no
        Match all
      '';
    };

    services.squid = {
      enable = true;
      # Replace the upstream defaults, which otherwise allow all localhost
      # traffic before a site-specific allowlist can restrict it.
      configText = ''
        http_port 127.0.0.1:3128
        visible_hostname github-actions-proxy
        pid_filename /run/squid.pid
        cache_effective_user squid squid
        cache_log stdio:/var/log/squid/cache.log
        cache_store_log none
        cache deny all
        forwarded_for delete

        # Hostnames only: do not log paths, query strings, or signed media URLs.
        logformat destinations %ts.%03tu %Ss/%03>Hs %rm %>rd
        access_log stdio:/var/log/squid/access.log destinations
        # logrotate renames the files; Squid only needs to reopen them.
        logfile_rotate 0

        acl runner src 127.0.0.1/32
        acl web_ports port 80 443
        acl tls_port port 443
        acl CONNECT method CONNECT
        # Squid rewrites 0.0.0.0/0 to "all" (including IPv6); use two halves.
        acl public_families dst 0.0.0.0/1 128.0.0.0/1 2000::/3
        acl nonpublic dst 0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8
        acl nonpublic dst 169.254.0.0/16 172.16.0.0/12 192.0.0.0/24 192.0.2.0/24
        acl nonpublic dst 192.88.99.0/24 192.168.0.0/16 198.18.0.0/15
        acl nonpublic dst 198.51.100.0/24 203.0.113.0/24 224.0.0.0/4 240.0.0.0/4
        acl nonpublic dst 2001::/23 2001:db8::/32 2002::/16 3fff::/20
        # -n disables reverse DNS matching for literal IP destinations.
        acl allowed_domains dstdom_regex -n -i ${
          lib.concatMapStringsSep " " domainPattern cfg.allowedDomains
        }

        http_access deny !runner
        http_access deny manager
        http_access deny !web_ports
        http_access deny CONNECT !tls_port
        http_access deny !allowed_domains
        http_access deny !public_families
        http_access deny nonpublic
        http_access allow runner allowed_domains
        http_access deny all
      '';
    };

    services.logrotate.enable = true;
    services.logrotate.settings.github-actions-proxy = {
      files = [ "/var/log/squid/*.log" ];
      frequency = "weekly";
      rotate = 4;
      compress = true;
      delaycompress = true;
      missingok = true;
      notifempty = true;
      create = "0640 squid squid";
      sharedscripts = true;
      postrotate = "${pkgs.systemd}/bin/systemctl kill --kill-whom=main --signal=USR1 squid.service >/dev/null 2>&1 || true";
    };
  };
}
