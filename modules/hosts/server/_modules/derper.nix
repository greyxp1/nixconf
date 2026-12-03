{config, lib, pkgs, ...}: let
  cfg = config.services.tailscale.derper;
  oauthSecret = config.security.nix-secrets.secrets."server/tailscale-oauth".path;
in {
  security.nix-secrets.secrets."server/tailscale-oauth" = {};

  services.tailscale.derper = {
    enable = true;
    domain = "greyxp1.root.sx";
    configureNginx = false;
    verifyClients = true;
  };

  systemd.services.derper-port-mapping = {
    description = "Renew the DERP STUN port mapping and sync its public IPv4";
    after = ["network-online.target" "tailscaled.service" "nix-secrets-activate.service"];
    wants = ["network-online.target"];
    path = [pkgs.curl pkgs.diffutils pkgs.jq pkgs.perl pkgs.tailscale];
    script = ''
      set -o pipefail
      if ! mapping=$(${pkgs.libnatpmp}/bin/natpmpc -g 192.168.1.1 -a 3478 3478 udp 3600 2>&1) ||
        [[ "$mapping" != *"Mapped public port 3478 "* ]]; then
        printf 'NAT-PMP could not map UDP port 3478:\n%s\n' "$mapping" >&2
        exit 1
      fi

      public_ip=$(sed -n 's/^Public IP address : //p' <<< "$mapping")
      octet='([0-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5])'
      if [[ ! "$public_ip" =~ ^$octet\.$octet\.$octet\.$octet$ ]]; then
        echo "NAT-PMP did not report a valid public IPv4 address" >&2
        exit 1
      fi
      current_ip=$(tailscale debug derp-map | jq -r '
        .Regions["900"].Nodes[]? | select(.Name == "900a") | .IPv4 // ""
      ')
      [[ "$public_ip" != "$current_ip" ]] || exit 0
      source ${lib.escapeShellArg oauthSecret}
      : "''${CLIENT_ID:?Missing OAuth client ID}" "''${CLIENT_SECRET:?Missing OAuth client secret}"

      api=https://api.tailscale.com/api/v2
      request=(curl --fail --silent --show-error --max-time 8)
      token=$("''${request[@]}" --data-urlencode client_id@<(printf '%s' "$CLIENT_ID") \
        --data-urlencode client_secret@<(printf '%s' "$CLIENT_SECRET") \
        --data grant_type=client_credentials "$api/oauth/token" \
        | jq -er '.access_token | strings | select(length > 0)')
      unset CLIENT_ID CLIENT_SECRET

      policy="$RUNTIME_DIRECTORY/policy.hujson"
      etag=$(printf 'Authorization: Bearer %s\n' "$token" | "''${request[@]}" --header @- \
        --header 'Accept: application/hujson' --output "$policy" \
        --write-out '%header{etag}' "$api/tailnet/-/acl")
      : "''${etag:?Missing Tailscale policy ETag}"
      # Skip comments and string contents when matching the node and its fields.
      perl -0777 -pe '
        BEGIN { $ip = shift @ARGV }; $comment = qr{//[^\n]*|/\*.*?\*/}s; $gap = qr{(?:\s|$comment)*};
        $string = qr{"(?:\\.|[^"\\])*"}; $literal = qr{$string|$comment}; $skip = qr{$literal(*SKIP)(*F)};
        s{$skip|\{(?:$literal|[^{}"/]++|/(?![/*]))*\}}{($node = $&) =~ /"Name"$gap:$gap"900a"|$skip/ &&
          $node =~ /"HostName"$gap:$gap"greyxp1\.root\.sx"|$skip/ && ++$nodes && ($fields += $node =~ s{("IPv4"$gap:$gap)$string|$skip}{$1"$ip"}g); $node}ge;
        END { die "Expected one IPv4 field for DERP node 900a\n" unless $nodes == 1 && $fields == 1 }
      ' "$public_ip" "$policy" > "$policy.updated"
      if ! cmp -s "$policy" "$policy.updated"; then
        printf 'Authorization: Bearer %s\n' "$token" | "''${request[@]}" --header @- \
          --header "If-Match: $etag" --header 'Content-Type: application/hujson' \
          --data-binary "@$policy.updated" --output /dev/null "$api/tailnet/-/acl"
        printf 'Updated DERP Region 900 IPv4 to %s\n' "$public_ip"
      fi
    '';
    serviceConfig = {
      Type = "oneshot";
      RuntimeDirectory = "derper-port-mapping";
      RuntimeDirectoryMode = "0700";
      TimeoutStartSec = "45s";
    };
  };

  systemd.timers.derper-port-mapping = {
    wantedBy = ["timers.target"];
    timerConfig = {
      OnBootSec = "30s";
      OnUnitActiveSec = "5min";
    };
  };

  services.caddy.virtualHosts."greyxp1.root.sx".extraConfig = ''
    @derp path /derp /derp/* /generate_204 /bootstrap-dns
    handle @derp {
      reverse_proxy 127.0.0.1:${toString cfg.port}
    }
  '';
}
