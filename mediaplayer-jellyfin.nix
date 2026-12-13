{ config, pkgs, lib, ... }:
{
  # Lets jellyfin-sleep-inhibit (below) hold a sleep inhibitor.
  imports = [ ./sleep-inhibit-polkit.nix ];

  # Media server for the LG (webOS) TV. Web UI / setup: http://localhost:8096
  # Runs as simon so it can read media in ~ without permission fiddling.
  services.jellyfin = {
    enable = true;
    openFirewall = true; # 8096/tcp + discovery ports, so the TV app finds it
    user = "simon";

    # NVENC/NVDEC on the RTX 4060. Nix owns encoding.xml: transcoding changes
    # made in the web dashboard are overwritten on service restart.
    forceEncodingConfig = true;
    hardwareAcceleration = {
      enable = true;
      type = "nvenc";
      device = "/dev/nvidia0";
    };
    transcoding = {
      enableHardwareEncoding = true;
      hardwareDecodingCodecs = {
        h264 = true;
        hevc = true;
        hevc10bit = true;
        vp8 = true;
        vp9 = true;
        av1 = true;
        mpeg2 = true;
        vc1 = true;
      };
      hardwareEncodingCodecs = {
        hevc = true;
        av1 = true; # Ada (40-series) can encode AV1
      };
    };
  };
  # The module only allows `device`; CUDA also needs the control/uvm nodes.
  systemd.services.jellyfin.serviceConfig.DeviceAllow = [
    "/dev/nvidiactl rw"
    "/dev/nvidia-uvm rw"
    "/dev/nvidia-uvm-tools rw"
    "/dev/nvidia-modeset rw"
  ];

  # Keep the PC awake while Jellyfin is playing something, so the 30 min idle
  # auto-suspend doesn't cut off the TV. Polls the Sessions API every minute
  # and holds a sleep inhibitor while anything plays, plus a 15 min grace
  # period after it stops/pauses. Needs an API key (Dashboard → API Keys) in
  # ~/.config/jellyfin-sleep-inhibit/api-key. Polkit rule for the inhibitor:
  # sleep-inhibit-polkit.nix. Check: `systemd-inhibit --list`, `journalctl -u jellyfin-sleep-inhibit`.
  systemd.services.jellyfin-sleep-inhibit = {
    description = "Block sleep while Jellyfin is streaming";
    after = [ "jellyfin.service" ];
    partOf = [ "jellyfin.service" ];
    # multi-user.target too, so nixos-rebuild switch starts it even when
    # jellyfin itself isn't restarted.
    wantedBy = [ "jellyfin.service" "multi-user.target" ];
    serviceConfig = {
      User = "simon";
      Restart = "always";
      RestartSec = 30;
      ExecStart = pkgs.writeShellScript "jellyfin-sleep-inhibit" ''
        set -u
        keyfile=/home/simon/.config/jellyfin-sleep-inhibit/api-key
        grace=900
        last=0
        pid=""
        warned=0
        while true; do
          playing=0
          if [ -r "$keyfile" ]; then
            if out=$(${pkgs.curl}/bin/curl -fsS -m 10 \
                 -H "Authorization: MediaBrowser Token=\"$(< "$keyfile")\"" \
                 http://127.0.0.1:8096/Sessions); then
              if ${pkgs.jq}/bin/jq -e \
                   'any(.[]; .NowPlayingItem != null and (.PlayState.IsPaused | not))' \
                   <<<"$out" >/dev/null; then
                playing=1
              fi
            fi
          elif [ "$warned" = 0 ]; then
            echo "no API key at $keyfile, not inhibiting sleep"
            warned=1
          fi

          now=$(date +%s)
          [ "$playing" = 1 ] && last=$now
          if [ $((now - last)) -lt "$grace" ]; then
            if [ -z "$pid" ] || ! kill -0 "$pid" 2>/dev/null; then
              ${pkgs.systemd}/bin/systemd-inhibit --what=sleep --who=jellyfin \
                --why="Streaming to TV" sleep infinity &
              pid=$!
              echo "playback detected, holding sleep inhibitor"
            fi
          elif [ -n "$pid" ]; then
            kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
            pid=""
            echo "playback stopped, released sleep inhibitor"
          fi
          sleep 60
        done
      '';
    };
  };
}
