# Let simon's background services (no login session) hold a sleep inhibitor
# via `systemd-inhibit --what=sleep`, so Plasma's idle auto-suspend doesn't
# kill them halfway. Used by email-triage (triage.nix, classy.nix) and the
# Jellyfin playback inhibitor (mediaplayer-jellyfin.nix); import it from
# every module that relies on it (the module system dedups imports).
{ ... }:
{
  security.polkit.extraConfig = ''
    polkit.addRule(function(action, subject) {
      if (action.id == "org.freedesktop.login1.inhibit-block-sleep"
          && subject.user == "simon") {
        return polkit.Result.YES;
      }
    });
  '';
}
