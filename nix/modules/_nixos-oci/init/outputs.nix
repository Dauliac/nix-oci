# Init system outputs: the system closure that becomes PID 1.
#
# With `boot.isContainer = true` (set in base.nix) nixpkgs builds
# `${toplevel}/init` as the stage 2 script rather than the systemd binary,
# so running it performs activation and then execs systemd. That is why
# this mode gets activation scripts and tmpfiles for free, and why execing
# systemd directly would not.
{
  config,
  lib,
  ...
}:
let
  isSystemd = config.oci.container.init == "systemd";
in
{
  options.oci.container._output.initToplevel = lib.mkOption {
    type = lib.types.nullOr lib.types.package;
    internal = true;
    readOnly = true;
    description = ''
      The evaluated NixOS system closure, when the container runs an init
      system. Image builders add it as a closure-only layer and point the
      entrypoint at its `init`. Null when `init = "none"`.

      Deliberately NOT routed through `oci.container.extraPackages`: that
      feeds a `buildEnv` which links and dereferences `/etc`, baking an
      `/etc` that NixOS activation then fights at runtime.
    '';
    default = if isSystemd then config.system.build.toplevel else null;
  };
}
