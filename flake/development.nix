{
  inputs,
  ...
}:
{
  perSystem =
    { pkgs, ... }:
    {
      inherit (import (inputs.nixweave.outPath + "/lib/formatting.nix") { inherit pkgs; }) formatter;

      devShells.default = pkgs.mkShell {
        packages = with pkgs; [
          nixfmt
          statix
          nix-tree
          go
          nodejs_22
          just
          fzf
        ];
        shellHook = ''
          echo "dotfiles devShell — run 'just' to list commands, or 'just menu' for an interactive launcher."
        '';
      };
    };
}
