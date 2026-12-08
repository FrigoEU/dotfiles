# ~/projects/email-triage-school on every machine that imports this (desktop
# via classy.nix, laptop via slim5.nix). Triage state lives on the school
# repo's bitbucket remote (see lib/triage-git.ts there): metadata under
# refs/triage/<id>/meta, each issue's change on a triage/<id>/<issue> branch.
# So any machine can run it: a thread is claimed with a push, a second
# machine skips it.
#
# Per machine, by hand: ~/.mbsyncrc, ~/.secrets (GOOGLE_APP_PASSWORD),
# `mu init --maildir ~/Mail && mu index`, `claude login`, both repos cloned
# (+ the school repo's .env/node_modules), and an ssh key for bitbucket that
# works without the agent (the services have none).

{ pkgs, ... }:

let
  # Claude Code account for the agents.
  claudeEnv = [ "CLAUDE_CONFIG_DIR=/home/simon/.claude" ];

  # `nix develop` replaces PATH; put git/ssh/emacsclient/claude back.
  userPath = "/run/wrappers/bin:/etc/profiles/per-user/simon/bin:/run/current-system/sw/bin";
in
{
  # Let simon's background jobs (no login session) hold a sleep inhibitor,
  # so Plasma's idle auto-suspend doesn't kill them halfway.
  security.polkit.extraConfig = ''
    polkit.addRule(function(action, subject) {
      if (action.id == "org.freedesktop.login1.inhibit-block-sleep"
          && subject.user == "simon") {
        return polkit.Result.YES;
      }
    });
  '';

  # Download mail, then triage unread classy.school / EmailTriage-labeled
  # threads with Claude Code agents. `nix develop` picks up that project's
  # own flake.nix for node/tsx; mbsync/mu/msmtp/claude-code are in
  # systemPackages (configuration-shared.nix). Test manually with
  # `systemctl start email-triage`, watch with `journalctl -u email-triage -f`.
  systemd.services.email-triage = {
    description = "Download mail, then run classy.school email-triage agents";
    serviceConfig = {
      Type = "oneshot";
      User = "simon";
      WorkingDirectory = "/home/simon/projects/email-triage-school";
      Environment = claudeEnv;
      ExecStart = pkgs.writeShellScript "email-triage-run" ''
        set -e
        cd /home/simon/projects/email-triage-school
        # After resume, Wi-Fi takes a few seconds to reconnect; wait for DNS.
        for _ in $(seq 60); do
          ${pkgs.getent}/bin/getent hosts imap.gmail.com >/dev/null && break
          sleep 1
        done
        ${pkgs.systemd}/bin/systemd-inhibit --what=sleep --who=email-triage --why="triaging mail" \
          ${pkgs.nix}/bin/nix develop --command sh -c 'PATH="$PATH:${userPath}" && npx tsx download.ts && npx tsx triage.ts'
      '';
    };
  };

  # Persistent: a machine that was off/asleep at these times runs it as soon
  # as it's back. The desktop additionally wakes for 02:00/07:00 (classy.nix).
  systemd.timers.email-triage = {
    description = "Run email-triage at 10pm";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = [ "22:00" ];
      Persistent = true;
    };
  };

  # Review dashboard on http://localhost:4100. A *user* service, not a system
  # one like email-triage.service: the row actions shell out to emacsclient,
  # which needs the running session's XDG_RUNTIME_DIR to find the daemon
  # socket. Watch with `journalctl --user -u email-triage-server -f`.
  #
  # > systemctl --user restart email-triage-server
  home-manager.users.simon.systemd.user.services.email-triage-server = {
    Unit.Description = "classy.school email-triage review dashboard";
    Install.WantedBy = [ "default.target" ];
    Service = {
      ExecStart = pkgs.writeShellScript "email-triage-server-run" ''
        cd /home/simon/projects/email-triage-school
        exec ${pkgs.nix}/bin/nix develop --command sh -c 'PATH="$PATH:${userPath}" exec npx tsx server.tsx'
      '';
      Restart = "always";
      RestartSec = 5;
    };
  };
}
