# Home Manager module: a user timer that runs the bump-sentinel sweep.
#
# A user unit runs as the person whose claude login and GitHub token the sweep
# needs, so the host passes the gh and claude packages it wants used (for
# example a gh wrapper that reads its token from a secret store).
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.bump-sentinel-sweep;
  sweep = pkgs.callPackage ../../packages/bump-sentinel-sweep.nix { };
in
{
  options.services.bump-sentinel-sweep = {
    enable = lib.mkEnableOption "the bump-sentinel sweep timer";

    owner = lib.mkOption {
      type = lib.types.str;
      description = "GitHub user or organization whose pull requests the sweep reviews.";
    };

    model = lib.mkOption {
      type = lib.types.str;
      description = "Model id passed to claude.";
    };

    bots = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      description = ''
        App names of the bots whose pull requests the sweep reviews, such as
        [ "dependabot" "renovate" ]: names only, without "[bot]" or "app/".
        Must match the caller's trusted-bots input of the workflow.
      '';
    };

    onCalendar = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      description = "systemd calendar expressions on which the sweep runs.";
    };

    onFailure = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Units to start when a sweep run fails.";
    };

    gh = lib.mkOption {
      type = lib.types.package;
      description = "The gh package the sweep uses; it must be logged in with repo scope.";
    };

    claude = lib.mkOption {
      type = lib.types.package;
      description = "The claude package the sweep uses; it must be signed in.";
    };
  };

  config = lib.mkIf cfg.enable {
    systemd.user.services.bump-sentinel-sweep = {
      Unit = {
        Description = "Review the held bot pull requests of ${cfg.owner}";
        OnFailure = cfg.onFailure;
      };

      Service = {
        Type = "oneshot";
        Environment = [
          "PATH=${
            lib.makeBinPath [
              cfg.gh
              cfg.claude
            ]
          }"
        ];
        ExecStart = "${lib.getExe sweep} ${lib.escapeShellArg cfg.owner} ${lib.escapeShellArg cfg.model} ${lib.escapeShellArg (builtins.toJSON cfg.bots)}";
      };
    };

    systemd.user.timers.bump-sentinel-sweep = {
      Unit.Description = "Review the held bot pull requests of ${cfg.owner}";

      Timer = {
        OnCalendar = cfg.onCalendar;
        Persistent = true;
        Unit = "bump-sentinel-sweep.service";
      };

      Install.WantedBy = [ "timers.target" ];
    };
  };
}
