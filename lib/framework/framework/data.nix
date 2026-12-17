# Shared directory/data loading for host and Home Manager composition.
{
  importData =
    {
      path,
      args,
      fallback ? { },
    }:
    let
      value = if builtins.pathExists path then import path else fallback;
    in
    if builtins.isFunction value then value args else value;

  loadRoles =
    {
      root,
      names,
      target ? null,
    }:
    map (
      name:
      let
        role = import (root + "/${name}.nix");
      in
      if target != null && builtins.isAttrs role && builtins.hasAttr target role then
        role.${target} or { }
      else
        role
    ) names;
}
