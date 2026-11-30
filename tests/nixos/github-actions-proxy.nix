{ pkgs }:
let
  keys = import (pkgs.path + "/nixos/tests/ssh-keys.nix") pkgs;
in
pkgs.testers.nixosTest {
  name = "github-actions-proxy";

  nodes.proxy = {
    imports = [ ../../modules/github-actions-proxy.nix ];
    _module.args.settings.githubActionsProxy = {
      enable = true;
      authorizedKeys = [ keys.snakeOilEd25519PublicKey ];
      allowedDomains = [
        "example.com"
        "*.example.com"
      ];
    };
    services.openssh = {
      enable = true;
      settings = {
        PasswordAuthentication = false;
        KbdInteractiveAuthentication = false;
      };
    };
    services.logrotate.extraArgs = [ "--force" ];
    networking.extraHosts = ''
      93.184.216.34 example.com www.example.com deep.sub.example.com denied.example notexample.com example.com.evil.example
      127.0.0.1 private.example.com
      169.254.169.254 metadata.example.com
      ::1 ipv6.example.com
      fd00::1 private-ipv6.example.com
      64:ff9b::7f00:1 nat64.example.com
    '';
    systemd.services.origin = {
      wantedBy = [ "multi-user.target" ];
      path = [
        pkgs.iproute2
        pkgs.openssl
      ];
      preStart = ''
        ip address replace 93.184.216.34/32 dev lo
        mkdir -p /run/proxy-origin
        openssl req -x509 -newkey rsa:2048 -nodes -days 1 \
          -subj /CN=www.example.com \
          -addext subjectAltName=DNS:www.example.com \
          -keyout /run/proxy-origin/key.pem -out /run/proxy-origin/cert.pem
      '';
      script = ''
        exec ${pkgs.python3}/bin/python -u - <<'PY'
        import http.server
        import ssl
        import threading

        class Handler(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                self.send_response(200)
                self.send_header("Content-Length", "15")
                self.end_headers()
                self.wfile.write(b"proxy-origin-ok")

        plain = http.server.ThreadingHTTPServer(("0.0.0.0", 80), Handler)
        tls = http.server.ThreadingHTTPServer(("0.0.0.0", 443), Handler)
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain("/run/proxy-origin/cert.pem", "/run/proxy-origin/key.pem")
        tls.socket = context.wrap_socket(tls.socket, server_side=True)
        threading.Thread(target=plain.serve_forever, daemon=True).start()
        tls.serve_forever()
        PY
      '';
    };
  };

  nodes.client.environment.systemPackages = [
    pkgs.curl
    pkgs.openssh
  ];

  testScript = ''
    import shlex

    start_all()
    proxy.wait_for_unit("sshd.service")
    proxy.wait_for_unit("squid.service")
    proxy.wait_for_unit("origin.service")
    proxy.wait_for_open_port(3128, "127.0.0.1")
    proxy.wait_for_open_port(443)
    client.succeed("install -m 600 ${keys.snakeOilEd25519PrivateKey} /tmp/key")
    host_key = proxy.succeed("cat /etc/ssh/ssh_host_ed25519_key.pub").strip()
    client.succeed("printf '%s\\n' " + shlex.quote("proxy " + host_key) + " > /tmp/known_hosts")
    ssh = ("ssh -i /tmp/key -o BatchMode=yes -o IdentitiesOnly=yes "
           "-o StrictHostKeyChecking=yes -o UserKnownHostsFile=/tmp/known_hosts "
           "-o ConnectTimeout=5 -o ExitOnForwardFailure=yes ")
    account = "github-actions-proxy@proxy"

    with subtest("forwarding-only SSH account"):
        client.succeed(ssh + "-M -S /tmp/tunnel -fNT "
                       "-L 127.0.0.1:3128:127.0.0.1:3128 " + account)
        client.fail(ssh + account + " id")
        client.fail(ssh + "-tt " + account + " true")
        client.fail(ssh + "-s " + account + " sftp")
        client.fail(ssh + "-W 127.0.0.1:22 " + account)
        client.fail(ssh + "-W 93.184.216.34:80 " + account)
        client.fail(ssh + "-W localhost:3128 " + account)
        client.fail(ssh + "-NT -R 127.0.0.1:9999:127.0.0.1:3128 " + account)
        client.succeed('ssh-keygen -q -t ed25519 -N "" -f /tmp/wrong-key')
        client.fail(ssh.replace("/tmp/key", "/tmp/wrong-key") + "-W 127.0.0.1:3128 " + account)
        effective = proxy.succeed(
            "sshd -T -f /etc/ssh/sshd_config -C user=github-actions-proxy,host=client,addr=192.168.1.1")
        for setting in ["maxsessions 0", "allowtcpforwarding local",
                        "allowstreamlocalforwarding no", "allowagentforwarding no",
                        "x11forwarding no", "permittunnel no", "permituserrc no"]:
            assert setting in effective.lower(), effective

    curl = 'curl --silent --show-error --max-time 10 --noproxy "" --proxy http://127.0.0.1:3128 '
    with subtest("HTTP and HTTPS through the tunnel"):
        for host in ["example.com", "www.example.com", "deep.sub.example.com"]:
            assert client.succeed(curl + "--fail http://" + host) == "proxy-origin-ok"
        certificate = proxy.succeed("cat /run/proxy-origin/cert.pem")
        client.succeed("printf '%s' " + shlex.quote(certificate) + " > /tmp/origin.pem")
        client.fail(curl + "--fail https://www.example.com")
        assert client.succeed(curl + "--fail --cacert /tmp/origin.pem https://www.example.com/?secret=not-in-log") == "proxy-origin-ok"
        client.succeed(curl + "--fail 'http://www.example.com/private-path?secret=not-in-log'")

    with subtest("default-deny domains, ports, and private destinations"):
        for host in ["denied.example", "notexample.com", "example.com.evil.example",
                     "private.example.com", "metadata.example.com",
                     "ipv6.example.com", "private-ipv6.example.com", "nat64.example.com",
                     "93.184.216.34", "[::1]"]:
            assert client.succeed(curl + "-o /dev/null -w '%{http_code}' http://" + host) == "403", host
        assert client.succeed(curl + "-o /dev/null -w '%{http_code}' http://www.example.com:22") == "403"
        client.fail(curl + "--fail --proxytunnel http://www.example.com:80")
        client.fail("curl --fail --max-time 3 --noproxy '*' http://proxy:3128")
        proxy.wait_until_succeeds("grep -F 'www.example.com' /var/log/squid/access.log")
        proxy.fail("grep -E 'not-in-log|private-path' /var/log/squid/access.log")
        proxy.succeed("ss -ltn | grep '127.0.0.1:3128'")

    with subtest("log rotation preserves access logging and forwarding"):
        proxy.succeed("systemctl start logrotate.service")
        client.succeed(curl + "--fail http://www.example.com")
        proxy.wait_until_succeeds("grep -F 'www.example.com' /var/log/squid/access.log")

    client.succeed(ssh + "-S /tmp/tunnel -O exit " + account)
    client.fail(curl + "--fail http://www.example.com")
  '';
}
