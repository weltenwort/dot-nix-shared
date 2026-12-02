# Takes the flake inputs so packages can come from llm-agents.nix.
# Installs paseo wrapped with npm on its PATH; see ../packages/paseo.nix.
#
# Also defines an opt-in systemd user service that runs the daemon in the
# foreground (`paseo daemon run`); see custom.paseo.daemon.enable.
{ inputs }:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  llmPkgs = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system};
  cfg = config.custom.paseo.daemon;

  paseoPkg = import ../packages/paseo.nix {
    inherit pkgs;
    inherit (llmPkgs) paseo;
  };

  # Run the profile's paseo, not a store path, so the unit text only depends on
  # the paseo version through X-Restart-Triggers (see restartOnUpgrade).
  paseoBin = "${config.home.profileDirectory}/bin/paseo";

  # The daemon hands its own environment to the agents and terminals it
  # spawns, and the systemd user manager may start with a minimal PATH, so
  # spell out the usual nix/system locations.
  servicePath = cfg.extraPath ++ [
    "/run/wrappers/bin"
    "${config.home.profileDirectory}/bin"
    "/etc/profiles/per-user/${config.home.username}/bin"
    "/run/current-system/sw/bin"
    "/nix/var/nix/profiles/default/bin"
    "/usr/local/bin"
    "/usr/bin"
    "/bin"
    "/usr/sbin"
    "/sbin"
  ];
in
{
  options.custom.paseo.daemon = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Whether to run the paseo daemon as a systemd user service.";
    };

    extraPath = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "/home/me/.local/bin" ];
      description = "Directories prepended to the daemon's PATH, which agents and terminals it spawns inherit.";
    };

    restartOnUpgrade = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Whether `home-manager switch` restarts the daemon when the paseo
        package changes. A restart stops everything the service started: all
        agents lose their in-progress turns, terminals are closed, and a switch
        run from a paseo terminal loses its shell. When false, run
        `systemctl --user restart paseo` to pick up a new version.
      '';
    };
  };

  config = lib.mkMerge [
    {
      home.packages = [ paseoPkg ];
    }

    (lib.mkIf cfg.enable {
      assertions = [
        {
          assertion = config.systemd.user.enable;
          message = "custom.paseo.daemon.enable requires systemd user services (systemd.user.enable).";
        }
      ];

      systemd.user.services.paseo = {
        Unit = {
          Description = "Paseo daemon";
          Documentation = "https://paseo.sh";
          # Changes the unit text whenever the package changes, which makes
          # home-manager's activation restart the service.
          X-Restart-Triggers = lib.optional cfg.restartOnUpgrade paseoPkg;
        };
        Service = {
          ExecStart = "${paseoBin} daemon run";
          Environment = [ "PATH=${lib.concatStringsSep ":" servicePath}" ];
          # `paseo daemon stop` exits cleanly and should stay stopped.
          Restart = "on-failure";
          RestartSec = 5;
        };
        Install.WantedBy = [ "default.target" ];
      };
    })
  ];
}
