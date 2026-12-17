{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  secrets = config.security.nix-secrets;
  identityPath = "/persistent/secrets/age.key";
in {
  imports = [inputs.nix-secrets.nixosModules.default];

  security.nix-secrets = {
    enable = true;
    # The regular activation script can decrypt secrets before local accounts are created.
    activate.method =
      if
        builtins.any (entry: entry.enable && entry.neededForUsers) (
          builtins.attrValues secrets.secrets ++ builtins.attrValues secrets.templates
        )
      then "activationScripts"
      else "systemd";
    storage = ../../.secrets;
    storagePath = "/home/grey/Projects/nixconf/.secrets";
    identityPaths = [identityPath];
    recipientAliases.grey = "age1pq17cz35cyjpcvug6y3xcty6susj342uax2852qdv3vy5u4fua9rr4uygzj06t2gjnwjsf43s59cls5h0mgp28q8fr0zwh7v0qp252e76z6djgvvcur39z9nxr8ykvenvc4884n5jz4nn98p6dpav9rz99jngcrpzhne0zyuvjf3pfv0wj8sf4zq345qv8a7srk0q94uzr8n9vdeqy7d9xf53f36u2rcfzqgl78xf5exkmr0e22l6rfmeypc66lerep3qksmeq9td9kpfjxv07zjfyggrxqcav8ku6zrr5ztj95f2ghcw28yfgzzarv2h05psvfc7chg3gz9kc6dwcgu0vt8x7ufx2y2dtlt9eer9nn3fnhp6pxefvxwf4cxhz2kqgg3nv9cw6uxmpkw3djaqus8lvp8l3cf09kp0kdcv5zk62v32tt9k4jgj74f0c2z26txerlcxdxnzk4ws6pffqg0v6nf5aawf9e7dlnwy5pvka22q9f80y3algvxw6csqzmwln5xpy9qe6keq5mx4eukja0dvmul9t5cpqa2l34qj99hwkzc7d6pv7gfrz42e3p4ymhfy2ydnx372jxa4djzx3zwncphu4s5q8cagsgnxjw0h9meyn9nk3mwdzn3g2us99rn272vuujny4aggw2wjvv4vudndshwp9fskru4wze5y6el63fz4tn3xkyqdtg9dnzlqgcsmpx4d5vy6m3plhhwnkyz9szf44yeck9cgxy4xrp0d50y7vptu7vdusg5h44gqyhk8rrjdtlk624wyu6atwm2s33qeleuj5essq9ku594jd6n2dy9vghjje525zak5a69893pkhr0y92psjjsgda8mwp5q3s0p0lvnrqlytdsa24dlvr8dqxnzpxvvrck9s9uegslgm64u6vjqakrwyfydq72kdp3rqcxl28032u579578zvc9ec0048z6zkt27tjlvzz3rwtp6yper9w56s2avqsy55skmpdmrkalv6nxuqcul3fws30yey3jgkt3t6xmac9lrv2s2m79vc4utyg9f468dsscud2m3nmnpupafk62dkp048dtwske2efppg3uwtfsx9gz0sx4xcvqcmjdcg97s6vk3kh0aqe3zpwjkfcsfjl6ty6v9nal2rdgkl3nr0f24uc2mxact9rx7neyl8krryrvhmt49ez83u8cd8h7a5ce4cy79vazdsjhqxqraxqs9pt3azhr9ts6mndn5su9v5q2tt8gcvclrm0juultyefgy2gnxkyda9qcnr57qeucakjccpngm28vrfq7n6dc7x74xy6g39e7rqq9hztze3sfdmnecgsjyezvynkkm9x9kq6v33v6ev9vd5jj5gxrwkvawtz4vjpsc460crpqsegtf0swjjl7dr2hcthuaz2s3498d8jsezqpgvtlngk2lyy0qsy7rc9vq3twjde72mv006jasavyzwk95cx36l68mnuljyrhn6cp9dwnz602x0tfqzuxhg03axky9nxcv58sfuyn7xvlwmd48agwg4lxvqjz4rv2n8nm2vrqqrwsu0nvlhtdvr8nqh8tzu92xse2fvu9a37qq6hyqfzf0sw4kl2lmk5mycx4snutv4tv7h4nan2pkj3pqhvcx0u5683mf4p475ku52ja9jtrqz8x56xcnv5v5c4se86ck4as2f034347tmtpa9rdnmyxwrg95gtrvqt2x3scqp9pqn738hlzvnz8pcprqsn0wvsvxl4wfm6vjw3nz9hrmenda6037wczm5g7vgupx2w523gn3ekyv35fuulcncy4vjc3g3jz4j29htmjk8jxaaf0sa57haffx6hkm0dv993759920dlez9hnrr9kp7xq3gck03pvl4m69t0y9q064yeql3dpddssjgcxhmk2tws7av8r2ezkas95cwkqp3";
    defaultRecipients = ["grey"];
  };

  systemd.services.nix-secrets-activate = lib.mkIf (secrets.activate.enable && secrets.activate.method == "systemd") {
    before = ["systemd-tmpfiles-setup.service"];
    unitConfig.ConditionPathExists = ["|${identityPath}"];
  };

  environment.systemPackages = [
    (pkgs.writeShellApplication {
      name = "restore-secrets";
      runtimeInputs = [pkgs.age pkgs.coreutils pkgs.systemd];
      text = ''
        if (( EUID != 0 )); then
          echo "Run sudo restore-secrets." >&2
          exit 1
        fi
        key=${lib.escapeShellArg identityPath}
        if [[ -e $key || -L $key ]]; then
          echo "An age key is already installed." >&2
          exit 1
        fi
        identity=$(systemd-ask-password "Paste your age key")
        if ! recipient=$(printf '%s\n' "$identity" | age-keygen -y 2>/dev/null) ||
          [[ $recipient != ${lib.escapeShellArg secrets.recipientAliases.grey} ]]; then
          echo "This key cannot decrypt your nixconf secrets." >&2
          exit 1
        fi
        install -d -m700 -- "$(dirname -- "$key")"
        umask 077
        temporary=$(mktemp -- "$key.XXXXXXXX")
        trap 'rm -f -- "$temporary"' EXIT
        printf '%s\n' "$identity" > "$temporary"
        ln -T -- "$temporary" "$key"
        echo "Age key installed. Reboot to restore your secrets."
      '';
    })
  ];
}
