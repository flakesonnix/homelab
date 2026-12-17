{ pkgs, ... }: {
  imports = [
    (import ./mk-microvm.nix {
      name = "cups";
      ip = (import ./vm-ips.nix).cups;
      mem = 384; # RAM audit 3 kept 384: first-job filter chain (poppler/GS) needs the headroom over the 330M total
      vcpu = 1;
      tcpPorts = [
        22
        631
      ];
      udpPorts = [
        631
        5353
      ];
      volumes = [
        {
          image = "cups-etc.img";
          mountPoint = "/etc/cups";
          size = 256;
        }
      ];
      config = {
        imports = [
          ../../modules/nixos/cups.nix
        ];
        lucy.cups = {
          enable = true;
          extraConf = "ServerAlias cups.home.arpa";
          printers = [
            {
              name = "Lexmark-MX410";
              location = "mireo";
              deviceUri = "ipp://lexmark.home.arpa/ipp/print";
              # Driverless provisioning queries the physical printer during
              # cupsd's postStart and restarts the server while it is offline.
              # The MX410 supports PostScript; this built-in PPD works offline.
              model = "drv:///sample.drv/generic.ppd";
              ppdOptions = {
                PageSize = "A4";
                Option1 = "True";
                Duplex = "DuplexNoTumble";
              };
              isDefault = true;
            }
          ];
        };
      };
    })
  ];
}
