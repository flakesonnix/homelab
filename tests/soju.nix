{
  pkgs,
  lib,
  self,
}:
let
  host = self.nixosConfigurations.mireo.config;
  cert = pkgs.runCommand "soju-test-cert" { nativeBuildInputs = [ pkgs.openssl ]; } ''
    mkdir -p "$out"
    openssl req -x509 -newkey rsa:2048 -nodes -days 36500 \
      -subj '/CN=mireo.home.arpa' -addext 'subjectAltName=DNS:mireo.home.arpa' \
      -keyout "$out/key.pem" -out "$out/cert.pem" 2>/dev/null
  '';
in
assert host.services.soju.enable;
assert host.services.soju.listen == [ ":6697" ];
assert host.services.soju.hostName == "mireo.home.arpa";
assert host.services.soju.messageStoreDriver == "db";
assert host.services.soju.tlsCertificateKey == "/run/credentials/soju.service/tls-key";
assert builtins.elem 6697 host.networking.firewall.interfaces.tailscale0.allowedTCPPorts;
assert !(builtins.elem 6697 host.networking.firewall.allowedTCPPorts);
assert builtins.elem "br0" host.networking.firewall.trustedInterfaces;
assert builtins.elem "soju.service" host.sops.secrets.home-arpa-wildcard-key.restartUnits;
pkgs.testers.runNixOSTest {
  name = "mireo-soju";
  nodes.machine = { ... }: {
    imports = [ ../hosts/mireo/soju.nix ];
    # This fixture uses only a disposable test key; no production secrets.
    options.sops.secrets = lib.mkOption {
      type = lib.types.attrs;
      default = { };
    };
    config = {
      services.soju.tlsCertificate = lib.mkForce "${cert}/cert.pem";
      systemd.services.soju.serviceConfig.LoadCredential = lib.mkForce [ "tls-key:${cert}/key.pem" ];
      environment.systemPackages = [
        pkgs.openssl
        pkgs.python3
      ];
    };
  };
  testScript = ''
    machine.start()
    machine.wait_for_unit("soju.service")
    machine.wait_for_open_port(6697)
    machine.succeed("sojuctl user create -username testuser -password test-password")
    machine.succeed("echo | openssl s_client -connect 127.0.0.1:6697 -servername mireo.home.arpa -verify_hostname mireo.home.arpa -verify_return_error -CAfile ${cert}/cert.pem")
    machine.succeed("""python3 - <<'PY'
    import socket, ssl
    ctx = ssl.create_default_context(cafile="${cert}/cert.pem")
    with ctx.wrap_socket(socket.create_connection(('127.0.0.1', 6697)), server_hostname='mireo.home.arpa') as client:
        client.settimeout(10)
        client.sendall(b'PASS test-password\\r\\nNICK testuser\\r\\nUSER testuser 0 * :Test\\r\\n')
        response = bytes()
        while b' 001 ' not in response:
            data = client.recv(4096)
            assert data, response
            response += data
    PY""")
    machine.succeed("test -f /var/lib/soju/soju.db")
    machine.succeed("systemctl restart soju.service")
    machine.wait_for_unit("soju.service")
    machine.succeed("sojuctl user status testuser | grep -q testuser")
  '';
}
