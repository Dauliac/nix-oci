# Computed entrypoint outputs + assertions.
{
  config,
  lib,
  ...
}:
let
  cfg = config.oci.container;

  validSignals = [
    "SIGABRT"
    "SIGALRM"
    "SIGBUS"
    "SIGCHLD"
    "SIGCONT"
    "SIGFPE"
    "SIGHUP"
    "SIGILL"
    "SIGINT"
    "SIGIO"
    "SIGIOT"
    "SIGKILL"
    "SIGPIPE"
    "SIGPOLL"
    "SIGPROF"
    "SIGPWR"
    "SIGQUIT"
    "SIGSEGV"
    "SIGSTKFLT"
    "SIGSTOP"
    "SIGSYS"
    "SIGTERM"
    "SIGTRAP"
    "SIGTSTP"
    "SIGTTIN"
    "SIGTTOU"
    "SIGURG"
    "SIGUSR1"
    "SIGUSR2"
    "SIGVTALRM"
    "SIGWINCH"
    "SIGXCPU"
    "SIGXFSZ"
    # systemd as PID 1 interprets SIGRTMIN+3 as "shut down cleanly".
    "SIGRTMIN+3"
  ];

  # When an init system runs as PID 1 it is itself the entrypoint, so the
  # service-derived wrapper is not consulted at all.
  #
  # Gated on the plain `init` option, NEVER on _output.initToplevel.
  # That option is `system.build.toplevel`, which transitively contains the
  # whole evaluated system, so reading it from inside the eval closes an
  # infinite recursion. The actual `${toplevel}/init` entrypoint is therefore
  # computed by the image builders, which sit outside the eval.
  hasInit = cfg.init == "systemd";

  effectiveSystemdName =
    if cfg.resolvedSystemdServiceName != null then cfg.resolvedSystemdServiceName else cfg.mainService;
in
{
  config.assertions = [
    {
      assertion =
        hasInit
        || !(cfg.mainService == null && cfg.entrypoint == [ ] && config.oci.container.package == null);
      message = ''
        nix-oci: container has no entrypoint. None of the following are set:
          - `mainService` (auto-derives entrypoint from a NixOS service)
          - `entrypoint` (explicit command list)
          - `package` (package with meta.mainProgram)
        At least one must be set to produce a runnable container image.
      '';
    }
    {
      assertion =
        let
          sd = cfg._output.serviceData;
          hasServiceEntrypoint = sd != null && sd.execStart != null;
        in
        !(cfg.mainService != null && cfg.entrypoint != [ ] && hasServiceEntrypoint);
      message = ''
        nix-oci: both `mainService = "${toString cfg.mainService}"` and an explicit
        `entrypoint` are set. The service-derived entrypoint takes precedence and
        the explicit entrypoint will be silently ignored.
        Fix: remove the explicit `entrypoint` or remove `mainService`.
      '';
    }
    {
      # mainService is a single-process concept: it designates THE program a
      # container runs. Under an init system there is no such program, and
      # leaving the two combinable is not merely confusing, it is wrong.
      # Service adapters fire on mainService alone, with no init gate, and
      # set `oci.container.stopSignal = mkDefault "SIGTERM"`. That lands in
      # cfg.stopSignal, which _output.stopSignal consults BEFORE the systemd
      # branch, so the image ships SIGTERM. systemd as PID 1 does not shut
      # down on SIGTERM, so such a container hangs until the runtime's kill
      # timeout. Rejecting the combination removes the bug at its source,
      # rather than trying to order priorities between an adapter default
      # and a mode default.
      assertion = !(hasInit && cfg.mainService != null);
      message = ''
        nix-oci: `init = "systemd"` and `mainService = "${toString cfg.mainService}"`
        cannot be combined. With an init system, systemd runs the units and no
        single service is "the" entrypoint, so mainService has nothing to
        designate. Worse, its service adapter would still apply a
        single-process stop signal, which systemd does not treat as a
        shutdown request.
        Fix: drop `mainService` and let the units run, or use `init = "none"`.
      '';
    }
    {
      # Same class as the existing mainService-plus-entrypoint assertion:
      # refuse a setting that would be silently ignored. The image builders
      # substitute ${toplevel}/init, so an explicit entrypoint never runs.
      assertion = !(hasInit && cfg.entrypoint != [ ]);
      message = ''
        nix-oci: `init = "systemd"` and an explicit `entrypoint` cannot be
        combined. The image entrypoint is the evaluated system's own init, so
        the explicit entrypoint would be silently ignored.
        Fix: remove `entrypoint`, or use `init = "none"`.
      '';
    }
    {
      assertion =
        let
          effectiveStop = cfg._output.stopSignal;
        in
        effectiveStop == null || lib.elem effectiveStop validSignals;
      message = ''
        nix-oci: invalid stopSignal "${toString cfg._output.stopSignal}".
        Must be a valid POSIX signal name (e.g. SIGTERM, SIGQUIT, SIGINT).
        Valid values: ${lib.concatStringsSep ", " validSignals}
      '';
    }
    {
      assertion =
        let
          svcName = effectiveSystemdName;
        in
        svcName == null || config.systemd.services ? ${svcName};
      message = ''
        nix-oci: `mainService = "${toString cfg.mainService}"` but no systemd service
        "${toString effectiveSystemdName}" exists in the NixOS evaluation.
        This usually means:
          - The service module is not enabled (add `services.${toString cfg.mainService}.enable = true`)
          - The service name is misspelled
          - The service uses a different systemd unit name (check with a service adapter)
      '';
    }
  ];

  options.oci.container._output = {
    serviceData = lib.mkOption {
      type = lib.types.nullOr lib.types.attrs;
      internal = true;
      readOnly = true;
      default =
        if effectiveSystemdName != null then
          config.oci.lib.extractServiceData effectiveSystemdName
        else
          null;
    };

    servicePackage = lib.mkOption {
      type = lib.types.nullOr lib.types.package;
      internal = true;
      readOnly = true;
      default =
        if cfg.resolvedServicePackage != null then
          cfg.resolvedServicePackage
        else if cfg.mainService != null then
          config.services.${cfg.mainService}.package or null
        else
          null;
    };

    entrypoint = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      internal = true;
      readOnly = true;
      default =
        let
          sd = cfg._output.serviceData;
        in
        # Left empty under an init system: the builders substitute
        # ${toplevel}/init, which cannot be referenced from here.
        if hasInit then
          [ ]
        else if sd != null && sd.execStart != null then
          [ "${config.oci.lib.mkEntrypointScript sd}" ]
        else
          cfg.entrypoint;
    };

    stopSignal = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      internal = true;
      readOnly = true;
      description = "Graceful stop signal derived from systemd KillSignal or service adapter.";
      default =
        let
          sd = cfg._output.serviceData;
          fromSystemd = if sd != null then sd.killSignal else null;
        in
        if cfg.stopSignal != null then
          cfg.stopSignal
        else if hasInit then
          "SIGRTMIN+3"
        else
          fromSystemd;
    };

    workingDir = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      internal = true;
      readOnly = true;
      description = "Working directory derived from systemd WorkingDirectory, service dataDir, or user home.";
      default =
        let
          sd = cfg._output.serviceData;
          fromSystemd = if sd != null then sd.workingDirectory else null;
          fromService =
            if cfg.resolvedServiceDataDir != null then
              cfg.resolvedServiceDataDir
            else if cfg.mainService != null then
              config.services.${cfg.mainService}.dataDir or null
            else
              null;
        in
        if cfg.workingDir != null then
          cfg.workingDir
        else if fromSystemd != null then
          fromSystemd
        else if fromService != null then
          fromService
        else
          config.oci.lib.homeDir;
    };

    declaredVolumes = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      internal = true;
      readOnly = true;
      description = "OCI volume mount points derived from systemd StateDirectory, RuntimeDirectory, etc.";
      default =
        let
          sd = cfg._output.serviceData;
        in
        if sd != null then
          (map (d: "/run/${d}") sd.runtimeDirs)
          ++ (map (d: "/var/lib/${d}") sd.stateDirs)
          ++ (map (d: "/var/cache/${d}") sd.cacheDirs)
          ++ (map (d: "/var/log/${d}") sd.logDirs)
          ++ cfg.declaredVolumes
        else
          cfg.declaredVolumes;
    };
  };
}
