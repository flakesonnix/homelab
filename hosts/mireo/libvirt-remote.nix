# Dedicated client keys; private keys remain in each user's encrypted home
# on smolkitten. libvirt management intentionally grants host-level control.
{ config, ... }:
let
  keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFoxvW8tH0MR6ZnWJvDj1R88syWE8u4/CoxlPZsNu/KT smolkitten-lucy-mireo-libvirt"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBeZsLzS+N4HJ+gCW3ho0XFCxwR9CVHG5NlRqaDpxwTL smolkitten-natasha-mireo-libvirt"
  ];
in
{
  assertions = [
    {
      assertion = config.virtualisation.libvirtd.enable;
      message = "Smolkitten's remote virt-manager access requires libvirtd on mireo.";
    }
  ];
  # Keep forwarding available for SSH-tunneled graphical VM consoles.
  # No PTY, agent/X11 forwarding, or user rc execution with these keys.
  users.users.lucy.openssh.authorizedKeys.keys = map (key: "restrict,port-forwarding ${key}") keys;
}
