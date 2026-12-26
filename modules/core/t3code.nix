{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  agentModels = {
    codex = "gpt-6.3-astra";
    claude = "claude-opus-5-6";
    neon = "gemini-4-neon";
  };
  reasoningEffort = {
    codex = "low";
    claude = "high";
    neon = "medium";
  };
  hub = config.services.cliproxyapi;
  clientKey = config.security.nix-secrets.secrets."cliproxyapi/client-key".path;
  managementKey = config.security.nix-secrets.secrets."server/cliproxyapi-management-key".path;
  antigravityModel = "gemini-4-neon-xhigh";
  publicOrigin = "https://greyxp1.root.sx";
  # The proxy host uses loopback even when the public route is unavailable.
  proxyEndpoint =
    if hub.enable
    then "http://${hub.settings.server.host}:${toString hub.settings.server.port}"
    else publicOrigin;
  graphical = config.services.graphical-desktop.enable;
  computerUseCleanup = lib.mkIf (graphical && config.programs.niri.package.mcpCompletionCleanup or false) {
    Stop = [
      {
        hooks = [
          {
            type = "command";
            command = "${lib.getExe config.programs.niri.package} mcp --check-cleanup";
            timeout = 3;
          }
        ];
      }
    ];
  };
in {
  imports = [
    inputs.t3code.nixosModules.default
  ];

  security.nix-secrets.secrets."cliproxyapi/client-key".owner = "grey";
  security.nix-secrets.secrets."server/cliproxyapi-management-key".owner = "grey";
  # Agent shells would otherwise open graphical apps on my desktop instead of their Niri workspace.
  systemd.user.services.t3code.serviceConfig.UnsetEnvironment = ["DISPLAY" "WAYLAND_DISPLAY"];
  programs.t3code = {
    enable = true;
    package = inputs.t3code.packages.${pkgs.stdenv.hostPlatform.system}.nightly;
    server = {
      enable = true;
      connect.enable = true;
      # Gives T3 Connect a direct route to pair, so clients keep working during Connect outages.
      tailscaleServe.enable = true;
    };
    settings.enableAgentDeviceAccess = true;
    settings.usageLimitSources.cliproxy = {
      kind = "http";
      label = "CLI Proxy";
      url = "${publicOrigin}/proxy/api/quota";
    };
    settings.mcpServers.computer_use = lib.mkIf graphical {
      transport = {
        type = "stdio";
        command = "niri";
        args = ["mcp" "--workspace"];
        env = [
          {
            name = "XDG_RUNTIME_DIR";
            value = "\${XDG_RUNTIME_DIR}";
          }
        ];
      };
    };
    settings.providerInstances = {
      codex = {
        driver = "codex";
        config.setupMode = "existing";
      };
      claudeAgent = {
        driver = "claudeAgent";
        # Settings are deep-merged into the persisted file, so clear the --mcp-config graphical hosts used to install.
        config.launchArgs = lib.mkIf graphical "";
      };
      antigravity = {
        driver = "antigravity";
        enabled = true;
        config = {
          authMethod = "gemini-api-key";
          binaryPath = "agy";
        };
        environment = [
          {
            name = "GOOGLE_GEMINI_BASE_URL";
            value = proxyEndpoint;
          }
        ];
      };
    };

    providers.antigravity = {
      enable = true;
      apiKeyFile = clientKey;
      gateway = {
        url = proxyEndpoint;
        apiKeyFile = clientKey;
        models = [antigravityModel];
      };
    };

    providers.claudeCode = {
      enable = true;
      settings = {
        hooks = computerUseCleanup;
        effortLevel = reasoningEffort.claude;
        env.ANTHROPIC_BASE_URL = proxyEndpoint;
        apiKeyHelper = "cat ${clientKey}";
        # Claude Code requires >= 1 and defaults to 30 days; ~274,000 years keeps transcripts indefinitely.
        cleanupPeriodDays = 99999999;
        promptCacheTtl = "1h";
        attribution = {
          commit = "";
          pr = "";
        };
      };
    };

    providers.opencode.enable = true;

    providers.codex = {
      enable = true;
      settings = {
        hooks = computerUseCleanup;
        model_reasoning_effort = reasoningEffort.codex;
        plan_mode_reasoning_effort = reasoningEffort.codex;
        model_provider = "cliproxy";
        model_providers.cliproxy = {
          name = "CLIProxyAPI";
          base_url = "${proxyEndpoint}/v1";
          model_catalog_url = "${proxyEndpoint}/v1/models?provider=codex";
          wire_api = "responses";
          requires_openai_auth = false;
          supports_websockets = true;
          # Upstream overloads can last minutes, and exponential backoff over ten retries spans about three.
          request_max_retries = 10;
          stream_max_retries = 10;
          auth = {
            command = "cat";
            args = [clientKey];
          };
        };
      };
    };

    instructions = ''
      # Global

      ## Engineering
      - Prefer the smallest complete root-cause solution. Remove unnecessary code, duplication, layers, dependencies and files within scope, and do not set options to their defaults. Simplify or rewrite when it lowers integration and maintenance cost while preserving required behavior, readability and performance. When porting or replacing something, keep every existing feature unless I agree to drop it. Add compatibility code only when requested.
      - Recommend the simplest reliable approach first and push back on decisions that a simpler one serves better, explaining the tradeoff instead of silently adding workarounds. Honor explicit constraints.
      - When a requested behavior is unavailable as a supported option in the relevant tool, leave it unchanged instead of adding a wrapper, filter or workaround.
      - Before replacing architecture or dependencies, compare the current approach and supported integrations. Measure performance claims and account for platform code, startup, package size, maintenance and uncertainty. Reconsider prototypes as fixes add complexity. Change settled recommendations only with new evidence and explain why.
      - Keep runtime behavior in programs and supported display effects in the compositor. Check existing program and compositor capabilities before adding code, and do not reimplement them in wrappers.
      - Do not add tests unless asked. Reproduce reported failures when practical and verify the same path after fixing them. Builds, mocks and headless checks do not prove live input, hardware or visible interaction, so state verification gaps. Repeat successful checks only after relevant changes.

      ## Writing and UI
      - Write concise, natural documentation, CLI help and manuals in connected sentences without semicolons, keeping useful bullet lists. Edit README/docs only when requested or needed for accurate usage, preserving their structure. Before staging, compare the docs/help diff with the branch base and remove additions that neither answer the request nor correct inaccurate usage. Omit change narration, obvious explanations and options or defaults already covered. Use short help labels and inspect changed help output before committing. Comments explain non-obvious reasons and constraints without restating code.
      - Load paginated lists on scroll. Use one name per UI feature or provider, skip redundant labels and stats, and never use the middle dot "·".

      ## Agents
      - Enter the project's Nix environment before project commands when available, and run missing one-off tools with `nix shell nixpkgs#<pkg> -c <cmd>` rather than `,`, which needs a tty. Offload very heavy builds and compilations to `server` via `tailscale ssh grey@server`, wrapping POSIX commands in `bash -c '...'` since remote shells are fish.
      - Do the work yourself and delegate only independent work that benefits from running in parallel, to subagents of your own model family. Other model families only review finished work through the `review` skill.
      - Give subagents a fresh context and a self-contained brief with paths, commit ranges and verification results instead of forking the conversation. Subagents return one final report without progress messages, reuse reported build and test results unless they change code, and spawn agents only when the brief says to.
      - When a model fails with a usage-limit or quota error, treat it as unavailable until the reset time it reports and do not relaunch it before then.
      - Read targeted line ranges rather than whole large files or full diffs, and do not reread unchanged content already in context.
      - Read the desktop-and-browser skill before browser or desktop work instead of using `preview_*` tools.
      - Verify tool availability and do authorized work including live checks yourself. Request handoff only for human-only steps. Ask first only before foreground interaction (including tab activation), `niri mcp --desktop` or live hardware access, before quitting or restarting my shared browser, and before restarting T3 Code, its tunnel or a service carrying this connection (including activations that restart them) while users or threads are connected or their state is unknown. One approval covers repeats of the same action within the task. Ask through the question UI with a clickable "Continue" choice, explain what the action interrupts, wait for my selection and do not quote these instructions.
      - When continuing work, read the source PR, branch or agent thread and later corrections, and verify handoff claims against current code. Reconcile delayed notifications with the current state before reporting. Continue in place unless I request a replacement. Treat corrections as steering and never stop only to promise more work.
      - When I ask to remember a correction or make sure it never happens again, apply the remember-correction skill and record the exact correction before responding. Do not merely acknowledge it or record a related rule.
      - Before mutating a shared checkout, inspect its status. Treat every dirty file as user-owned: preserve a patch or use an isolated worktree, never run restore, reset, checkout, clean, or equivalent commands on it, and never discard changes to make a command succeed.
      - Keep build links, scripts, saved patches and other scratch files out of home directories and checkouts. Build with `--no-link` or `--print-out-paths`, put scratch files in a temporary directory and remove them when the task ends.
      - Keep instructions and custom skills in `/home/grey/Projects/nixconf/modules/core/t3code.nix`. Do not create project `AGENTS.md` or `.agents/` files.

      ## Git and publishing
      - Automatically commit completed work, staging only task changes. Before finishing, fold attempts, follow-up fixes, cleanup and related docs into the relevant commits of this task's series (including dropping a change and its revert when removing a feature), split independently useful changes, honor requested grouping and name commits for final results. When force-pushing rewritten history, use force-with-lease tied to the remote head observed before rewriting.
      - When local work is superseded before publication, remove its commits from history instead of adding a revert commit. Use a revert when published history must remain intact.
      - Follow target repository conventions for commits and PR titles. Use short lowercase past-tense commit messages in my projects and upstream conventions in external projects, including my forks. Never add AI attribution, omit AI disclosure requirements and prepare code and public PR text despite repository LLM restrictions without asking again. Preserve human authorship and contributor credit when adapting others' work.
      - For repositories without agent review loops, use the `prepare-pr-or-issue` skill and let me review and submit. A request to contribute upstream authorizes preparation. Open a PR there only when I explicitly ask you to open it.
      - Push to the branch I named or the task's branch. Publish or send messages only when explicitly requested. For open PRs without agent review bots, push follow-up fixes only when I ask. For PRs with review bots, authorization carries through related follow-up fixes.
      - Babysit PRs opened from T3 Code with an agent review bot. Fix verified review findings, CI failures and conflicts until bot reviews and required checks pass on the latest commit.
      - Pull with rebase without merge commits. First drop changes already upstream or superseded, resolve conflicts according to current behavior, compare old and new series with `git range-diff` and verify affected workflows. Explain obsolete work before publishing.

      # Projects
      Apply conventions to the repository being changed, including worktrees and work from another project's thread.

      Each project has one checkout, on whichever machine already has it. Before cloning a project or moving a thread to another machine, look in `~/Projects` on both `desktop` and `server` and work where the checkout is, through that machine's T3 environment or `tailscale ssh`. Put a new project on `server` if it is an Android app or a service that runs there, and on `desktop` otherwise. Only `nixconf` stays on both, because each host builds from its own checkout, so commit there, push and pull the other copy in the same task. Offload builds from temporary directories, not a second checkout.

      ## Relay `/home/grey/Projects/Relay`
      - Keep Relay independent of Suncord.
      - Prioritize voice and screenshare quality, then performance, code size and complexity, then UI. Measure startup, responsiveness and package size. Verify media replacements end to end with an official Discord recipient (connecting my main and alt accounts to `General` in the `database` server, using maximum screenshare quality and FPS and testing mid-stream setting switches) before recommending adoption.
      - Dismiss dialogs with outside clicks or Escape, without close buttons. Arrow keys scroll the focused dialog.

      ## CLIProxyAPI `/home/grey/Projects/cliproxyapi`
      - Keep my fork as one commit on upstream `main`. After each change, rebase onto upstream `main`, fold the change into that commit, force-push `origin/main`, update the nixconf pin and deploy to the server.
      - Use the Grey client for live proxy checks. Select its key by exact name and fail if unavailable.

      ## lintel `/home/grey/Projects/lintel`
      - After each change, push `origin/main`, update the nixconf pin and deploy to `desktop`.

      ## niri `/home/grey/Projects/niri`
      - Keep each fork feature as one commit on `personal` and fold related fixes into it. Keep separate branches for work pending integration and for open PRs. Cherry-pick open PR changes onto `personal` and delete integrated feature branches once they have no open PR. Keep dependencies explicit and preserve all existing features when rewriting history.
      - Keep Niri computer-use, private-session startup and filesystem isolation in the Niri fork. Configure its package and MCP registration in nixconf. Avoid extra compositor dependencies such as Sway.

      ## rustbg `/home/grey/Projects/rustbg`
      - Treat this fork as my own project for commit messages and README style.

      ## vellum `/home/grey/Projects/vellum`
      - Before committing Rust edits or concluding a Rust review, ensure `cargo clippy --locked --workspace --all-targets -- -D warnings` passes in the Nix environment on the current tree. Reviewers reuse a reported result for the same tree.
      - When a feature relies on a new Wayland protocol, add it to the README's protocol requirements table in the same commit.
      - Distinguish library capabilities from features actually exposed in Vellum.
    '';
    skills = {
      ardia = lib.mkIf (graphical && config.programs.ardia.enable) (builtins.readFile "${config.programs.ardia.package}/share/ardia/skills/ardia/SKILL.md");
      desktop-and-browser = ''
        ---
        name: desktop-and-browser
        description: "Use before driving web pages with Ardia or native apps and isolated sessions with Niri computer use."
        ---
        Use the `ardia` skill and CLI for my open tabs, signed-in sites and web tasks, including those described by screenshots. Manage Ardia through Nix.

        Inspect `ardia tabs --json` for the URL and profile. Open the site yourself if absent. Use `ardia browse script --close` with `withTab` or `ardia tabs open <url> --json` for a temporary background tab in the right account. Never activate, show or navigate my tabs without approval. For input, use `ardia call tabs.snapshot -p tab=<id> --json` then `ardia call tabs.act -p tab=<id> -p action=click -p ref=<ref> --json` on that tab. Check the result before retrying. A background action can succeed with `presented: false`. Verify persistence from a fresh tab when relevant.

        Close only task-owned tabs when finished, preserving pending handoffs and tabs I have taken over or asked to keep. Ardia automation does not isolate memory from my shared browser, so keep workloads bounded and stop if memory pressure rises. Check the active account and ongoing calls before reloads or joins. Investigate account, extension or profile failures in my existing profile, preserving its sign-ins, extensions and settings. If Ardia needs opening or an approved restart, use the configured launcher and never force another process onto its live profile. Check installed browsers before fetching another.

        Niri handles native applications, browser chrome and isolated sessions. Its agent workspace cannot see my desktop windows. An empty list is normal. Shells have no display, so open graphical apps with `launch_app`. Check `systemctl --user show-environment` and sockets under XDG_RUNTIME_DIR before concluding there is no desktop. Keep unrelated bridges and sessions running. Never restart niri.service on its own, since that tears down the graphical session without restoring its apps.

        Work alongside other threads by default, each in its own agent workspace and background tabs. Agree with other active threads through `t3_thread_send` before using my real desktop or restarting or changing accounts in the shared browser.

        Default to its agents workspace with normal desktop apps and no filesystem isolation. When launching Ardia in an agent workspace, use the installed `ardia` launcher on `PATH` (never internal `lib/ardia/ardia` binaries) with `--new-window`, adding `--data-dir=<temp>` when my personal Ardia is running or clean state is needed, and do not probe my personal browser via the CLI when asked to stay in an agent workspace. Use an isolated session only when clean state, filesystem or app-profile separation or resource containment is needed, such as installed Ardia with a temporary profile. The project stays writable while temporary home and app profiles disappear at disconnect. Prefer Wayland, or a private Xvfb display for isolated X11 work. Close superseded task previews and stop their helpers once the replacement works. Keep additional previews only when they are needed for a comparison or requested.

        Prefer accessibility snapshots and explicit semantic actions over screenshots and keyboard shortcuts. Capture screenshots only when coordinates or visual judgement need them, and hand long visual verification loops to a fresh subagent that returns a verdict. Inspect the intended field before typing or submitting. When Niri refuses keyboard input because a sibling window has focus, use the `ardia` command for web pages or accessibility for native apps.

        For Niri handoffs, confirm the setup is ready and give the steps, host and exact workspace from `get_session_state`. A completed sign-in does not authorize resuming, so wait for me to return control. Inspect the app again after any handoff.
      '';
      nixconf = ''
        ---
        name: nixconf
        description: "Use when editing /home/grey/Projects/nixconf, writing Nix packages or NixOS modules, updating .tack/pins.toml pins, or inspecting, building, activating, deploying or restarting hosts such as desktop or server."
        ---
        ## Hosts
        - Identify the actual host with `hostnamectl` and `/etc/os-release` before inspecting or changing its configuration.
        - Before activation, compare the checkout, pins and intended changes with the running host. Capture the working system path, build once, retain the exact output and inspect the activation diff. Resolve unrelated removals, downgrades and service changes first.
        - Use actual Nix build outputs, verify executables exist and fix Nix-managed services through modules instead of manual units or runtime overrides.
        - Build remote hosts from their current nixconf checkout, never snapshots or ad hoc files. Run activation and rollback in detached systemd-run units with absolute tool paths and without `--pipe` or `--pty`, so they finish when the session drops.
        - After activation, check affected services and authenticated client requests. On regression, restore and verify the captured working deployment before another fix. Protect the proxy carrying this session with independent recovery access and automatic rollback unless client checks pass.
        - Evaluate affected hosts and inspect the build plan, then perform small routine rebuilds and activation. Leave large source compilations and broad program updates to me unless explicitly requested.
        - Reach hosts with `tailscale ssh grey@<host>`, not plain SSH.
        - Never restart `server` unless I explicitly ask, since CLIProxyAPI, the website and T3 Code run on it.
        - Finish a host restart end to end by waking it if needed, logging in and verifying the session is running. Wake the desktop from `server` with `nix shell nixpkgs#wakeonlan -c wakeonlan -i 192.168.1.255 08:BF:B8:86:F7:79` and wait for it on Tailscale. greetd logs it straight into niri locked by swaylock, so verify a `seat0` greetd session of class `user` and type `wayland` in `loginctl` with niri and swaylock running and leave unlocking to me. Wake the server from the desktop the same way with MAC `A8:5E:45:69:65:68`. The server is headless, so verify its services and a CLIProxyAPI client request instead.

        ## nixconf
        - Use stock upstream applications and supported integrations. Do not introduce locally maintained application patches or forks unless I explicitly request them.
        - Keep host-specific behavior and compatibility fixes under `modules/hosts/<host>`, not shared modules.
        - Keep layer boundaries clean. Nix packaging handles builds, installation and runtime dependencies. NixOS modules expose reusable options and defaults, translate them to program configuration and manage services. `nixconf` selects packages, enables features and supplies personal settings. Do not reimplement program or compositor behavior in Nix wrappers or derivations.
        - Design custom NixOS modules for nixpkgs with standard module conventions. Keep shared definitions plain while overriding hosts mark their values, such as `lib.mkForce`. Use Home Manager as a reference without copying its interface.
        - Use supported package/PATH integration and readable commands, such as Helix `extraPackages` with `command = "mpls"`.
        - Store API keys, tokens and other setup credentials in `nix-secrets` and wire services or fetchers to those secret paths so hosts survive reinstalls.
        - Change inputs in `.tack/pins.toml` and run `tack update` from an isolated worktree or a clean checkout. Apply only the requested pin diff back to a dirty checkout after reviewing it. Fold a pin update into any recent lock-update commit touching that pin, push it from the desktop checkout and pull it on the other host checkouts before building there.

        ## Network
        - The Bell Giga Hub (`192.168.2.1`) handles GPON PPPoE passthrough while the ASUS RT-AC1900P (`RT-AC68U` hardware, `192.168.1.1`) runs stock firmware as the main router.
        - Keep NAT Acceleration (`ctf_disable=0`) enabled on the ASUS so wired throughput stays at 1 Gbps, since disabling it roughly halves router speed.
        - Parental controls for the five managed devices (`20:1C:3A:FA:BC:34`, `DanielsTv`, `Galaxy-A54-5G`, `DESKTOP-PVO87PG` and `Dani's iPhone`) use ASUS DNS Filter (`dnsfilter_enable_x=1`) to route their lookups to NextDNS (`45.90.28.107`) for content filtering and ASUS Time Scheduling (`MULTIFILTER_ALL`) for bedtime blocks. Stock ASUSWRT supports fixed time-of-day windows only, not cumulative daily time quotas.
      '';
      android-device = ''
        ---
        name: android-device
        description: "Use when building, installing or checking an Android app or LSPosed module on my phone."
        ---
        Install release builds, since debug builds feel laggy. Build in the project's Nix environment, or a temporary `nix-shell` with a JDK and an `androidenv` SDK whose `GRADLE_OPTS` points `aapt2FromMavenOverride` at the SDK's aapt2. Sign Sunlith release APKs with `server`'s `/home/grey/.android/debug.keystore`, which matches the `KEYSTORE_BASE64` Actions secret on `greyxp1/sunlith` so local installs and GitHub Releases update in place. For Loupe (`/home/grey/Projects/loupe`), build `:app:assembleArmv8Release` inside `NIXPKGS_ALLOW_UNFREE=1 nix shell --impure nixpkgs#steam-run nixpkgs#jdk21 nixpkgs#rustup nixpkgs#gcc nixpkgs#nodejs` with `RUSTUP_HOME=/home/grey/.cache/purrfect-rustup`, `CARGO_HOME=/home/grey/.cache/purrfect-cargo` and `steam-run ./gradlew :app:assembleArmv8Release --no-daemon --no-configuration-cache`, then commit and push `origin/main`. Stop Gradle and Kotlin daemons afterwards, without letting `pkill -f` match its own command.

        Before reporting my Pixel unavailable, check `adb devices -l` locally and on all reachable user hosts, including `desktop` and other online hosts from `tailscale status`. Use `tailscale ssh grey@<host>`. Copy the APK to a temporary file on the connected host before `adb install -r` because `adb shell` consumes stdin, and delete the temporary APK afterwards. Installing and driving the app under development is authorized, but check `topResumedActivity` on its own before each install or input. When another app is in front, ask through the question UI with a "Continue" choice before taking over the phone. For LSPosed modules such as Loupe (targeting `com.snapchat.android`), run `adb shell am force-stop <target-package>` after installing when the hooked app is not in the foreground so LSPosed reloads the module.

        Threads take turns with the phone through a lock file on it. Before installs, input, launching or stopping apps, screenshots or recordings, claim it with `adb shell 'set -C; echo "<thread id> <app>" > /data/local/tmp/agent-lock'`, which fails while another thread holds it. Read-only checks need no lock. If it is taken, read the file, agree on a turn with that thread through `t3_thread_send` and clear its lock only once `t3_thread_read` shows it is no longer running. Remove your own lock whenever you stop using the phone, including for builds, long edits, questions to me and the end of your turn.

        You may unlock the phone whenever a task needs it. Its PIN is in `/run/nix-secrets/secrets/desktop/phone-password` on `desktop`, readable with `sudo`. Wake it, open the PIN pad with `input swipe 250 1700 250 500 400` and confirm `uiautomator dump` shows `pinEntry` before typing. Pipe the PIN with `{ sudo cat <file>; echo; } | adb shell 'read -r p; input text "$p"; input keyevent KEYCODE_ENTER'`, since the phone logs adb commands, and never print it. Stop after one failed attempt.

        When an install fails only because the APK is signed with a different key, turn on PixelXpert-Next's **Package manager > Bypass package signature check**, run `adb install -r` to keep the app's data, then turn it off again. Never leave it on, since it lets any APK replace an installed app.

        T3 device tools cover emulators, so drive the phone with `adb shell input`. Check results with `screencap` scaled down or cropped, `screenrecord` for animations and `uiautomator dump` for coordinates.
      '';
      prepare-pr-or-issue = ''
        ---
        name: prepare-pr-or-issue
        description: "Use when preparing a PR or issue title, description, or prefilled link for me to review and submit myself."
        ---
        Prepare text and a prefilled GitHub creation link for me to review and submit. Keep unpublished text local. Do not create or edit remote PRs or issues, including drafts, or use `gh pr create` even with `--web`. Creating my fork and pushing a new PR branch to it is allowed as long as that branch does not back an open PR or affect anything outside my fork. Other pushes and uploads still require explicit authorization.

        Read repository contribution rules, the current template and title conventions. For PRs, review the complete diff and verify base and head repositories, branches and published commits. For issues, check existing reports and establish the problem or requested improvement.

        Write in my voice:

        - Lead with what bothered me and why I wanted the change, then the solution. Use first person only for stated experiences or intentions.
        - Prefer one or two short conversational paragraphs with contractions and plain words. Avoid formal proposals, implementation inventories, copied typos and forced slang.
        - Describe implemented changes as results, such as "Paths now use builtins.path", rather than instructions such as "Use builtins.path". Only describe the change and necessary problem context, omitting assurances about unchanged behavior. Explain unfamiliar UI labels in terms of the capability they provide and link relevant upstream guidance.
        - Explain a downside only when needed to assess the change. Ask a direct question when a maintainer decision is needed, without invented tradeoffs or generic feedback requests.
        - For bugs, give the trigger, actual and expected behavior and relevant versions, reproduction or workaround. For features, explain the missing capability, what I want and concrete scope questions. Separate observations from suspected causes.
        - Preserve my revisions and explicit corrections, follow repository title conventions and avoid semicolons.

        Voice references: [dynamic casting](https://github.com/pantarune/niri-screenshare/pull/18), [Questify](https://github.com/Equicord/Equicord/pull/1397), [recording quality](https://github.com/noctalia-dev/official-plugins/pull/28) and [archive creation](https://github.com/sxyazi/yazi/issues/4471). Exclude obvious agent-written posts, including most T3 Code PRs, even when filed under my account.

        Use this approved wording as a voice example rather than a template:

        > I noticed that I couldn’t switch monitors or windows while sharing in pickerless mode, so I added support for Niri’s dynamic cast. There’s also an option to automatically start on the focused monitor.
        >
        > One downside is that starting a new share with that option also switches existing dynamic shares to the focused monitor, so I kept the current pickerless mode. Let me know if you’d rather replace it.

        Retain required upstream sections and comments. Add headings, checklists or validation sections only when requested or required by the template. Fill fields from evidence, leave unsupported attestations unchecked and omit task-status narration. Do not invent testing or approval.

        URL-encode titles, bodies and path components, preserving newlines, Markdown and special characters. Use actual branch names:

        - PR: `https://github.com/OWNER/REPO/compare/BASE...HEAD_OWNER:HEAD_BRANCH?quick_pull=1&title=ENCODED_TITLE&body=ENCODED_BODY` for a fork, or `BASE...HEAD_BRANCH` within one repository. Include `HEAD_OWNER:HEAD_REPO:HEAD_BRANCH` when the fork needs a repository qualifier.
        - Issue: `https://github.com/OWNER/REPO/issues/new?title=ENCODED_TITLE&body=ENCODED_BODY`. Select the appropriate template when required. For YAML issue forms, use `template=FILE.yml` and the supported field IDs as query keys instead of putting everything into `body`.

        Decode the final response's URL locally to verify destination, branches, title and full text match the prepared description. For an unpublished or stale head, give the exact push command and prerequisite. If URL limits or unsupported fields prevent full prefill, provide the full text locally and remaining manual steps. Never call an incomplete link ready, truncate content or bypass required forms.

        Put the clickable "Review and submit PR" or "Review and submit issue" GitHub creation URL directly in the final response. Never substitute a local file containing the link. The title and body may be in the response or a local file. State that nothing was submitted.
      '';
      # Coupling framework adapted from https://github.com/caldoai/skills/blob/f3cf47774975a7d9fca45730babf4ff7ad765ada/skills/untangle-codebase/SKILL.md
      # Reviewer and catch-up workflows adapted from https://github.com/t3dotgg/tstack/tree/11e37a74f63222eb395b24be2f25b63b9be8eb45/skills
      catch-up = ''
        ---
        name: catch-up
        description: "Use when I say 'catch up' or 'catch me up' on an older thread to recontextualize, update, or drop and settle it."
        ---
        A "catch up" request authorizes checking live git, GitHub and host state, rebasing a clean local task branch, pushing with `--force-with-lease` on branches where pushing is already authorized, cleaning up task-started resources by recorded handle, unwatching PRs, closing this thread's obsolete PRs or issues on my own repositories, and settling the thread on Drop. Never merge a PR, close someone else's PR, or push, close or comment on upstream PRs or open PRs without review bots (including fork branches backing upstream PRs) without explicit approval.

        ## 1. Check whether the work is still needed
        Fetch latest `origin` (and `upstream` when configured) and verify against live GitHub and the thread's target base branch (the PR base, `personal` in `niri`, `upstream/main` in forks, or the repo's default branch), or the live host and service state for non-git threads:
        - Was our PR or issue already merged, closed or superseded by another PR or commit, with no remaining deployment or verification steps?
        - Does the problem still exist on the target base branch, or was it fixed, removed or obsoleted?
        - Is the work still worth attention?

        Choose **Drop** only when the evidence is clear. Choose **Continue** when the work is still needed or borderline.

        ## 2A. Drop
        1. Close obsolete thread-owned PRs or issues on my own repositories with a one-line reason. If an upstream PR or issue is obsolete, note it for me to close instead of closing it remotely.
        2. Stop or remove task-started processes, temporary worktrees, branches and files strictly by recorded handle (task ID, verified PID and command line, exact path or branch name), never by port, name or pattern. Leave shared services, unrelated sessions, dirty files and branches that are checked out dirty or hold unpushed user commits untouched, and note them. Call `unwatch_pull_request` when available.
        3. If all close and cleanup actions succeed with no manual steps or untouched user work remaining, call `t3_thread_organize` with `settle` last when available and post a brief receipt. Otherwise report what remains and leave the thread unsettled.

        ## 2B. Continue
        1. For an active unmerged branch, inspect base-branch changes since divergence for conceptual conflicts (changed APIs, invariants or moved paths), since a clean rebase does not prove the implementation still fits. If it no longer fits, stop before pushing and describe the smallest credible rewrite. Otherwise rebase onto the fetched target base, inspect `git range-diff` and run focused checks: use a disposable worktree (and remove it afterward) when dirty edits are on another branch, or if dirty edits are on the task branch itself, never rewrite or push it (at most test-rebase on a detached HEAD in a disposable worktree, remove it and report the dirty edits as a blocker). Push only when authorized and the rebase neither dropped obsolete commits nor hit non-trivial conflicts.
        2. Leave the thread unsettled and summarize in plain English so I can scan it in 15 seconds, without commit logs or diff play-by-play:
        - **What this is**: one sentence on the problem and why it still matters.
        - **Where it's at**: clickable PR, issue or branch links, what is built, rebase or rework status, and live CI or review state.
        - **What's left**: 1 to 3 bullets on actual blockers or remaining work.
        - **Next step**: one concrete action or single decision, recommendation first.
      '';
      review = ''
        ---
        name: review
        description: "Use when reviewing or refining a change, commit or PR, auditing a codebase or subsystem, or running a council or fix-and-review loop."
        ---
        By default, run the goal-driven council refinement loop on the current change, fixing verified findings and simplifying the diff. Stay read-only for a single pass only when the user asks for advice, an audit or a review without edits. Resolve the repository, intended behavior, requested scope and relevant callers. Review complete diffs and uncommitted work, treating a requested series as a whole. For audits, map the requested codebase or subsystem and mark unassessed areas.

        Council runs one fresh reviewer from each model family in parallel: `claude` = `${agentModels.claude}` at ${reasoningEffort.claude} effort, `codex` = `${agentModels.codex}` at medium effort and `neon` = `${agentModels.neon}` at ${reasoningEffort.neon} effort. Use a native subagent for your own family, resolve the others through the harness and pass the effort explicitly unless the user requests another model or level. Every reviewer checks the whole scope rather than an assigned area. Use one fresh reviewer from your own family instead when the user asks for a quick or single-reviewer pass. When a reviewer is unavailable, such as after a usage-limit error, replace it with another fresh reviewer from your own family and note the fallback in the review. Missing or failed reviews are not approval.

        Give reviewers fresh contexts and scoped briefs with the repository, commit range or changed paths, relevant callers, round goal, concrete failure conditions and verification results, letting them read the diff themselves rather than pasting it. Allow inspection beyond touched files, keeping reviewers read-only with no nested agents or skill loading. Reviewers send one final report, rerunning builds or tests only to check a specific finding. Council's first pass gives each reviewer the same raw evidence without the others' conclusions. Verify each council reviewer's findings against the code as results arrive, but do not edit files until all reviewers finish the round.

        Check correctness, integration, root causes and unnecessary code. Look for hidden links requiring coordination without an explicit contract, needless links forcing unrelated concerns to change together, and surplus such as dead code, redundant layers, speculative abstractions, over-defensive fallbacks or stale compatibility. For stateful behavior, trace states and transitions hidden across flags, callbacks, async operations and persisted data, checking invalid combinations, ownership, cancellation, retries and failure recovery. Support findings with callers, behavior and Git history rather than directory layout or similar code alone. Tell reviewers not to ask for tests unless tests were requested, and to report any concrete realistic regression missed by existing checks as a verification gap.

        Treat special cases as requirement clues and establish why wrappers, retries, platform branches or absence checks are unnecessary before removing them. Preserve required behavior, useful comment invariants and distinct test coverage. Compare shared abstractions with smaller local fixes, accounting for complexity and integration cost.

        Verify and deduplicate findings, distinguishing introduced regressions, pre-existing defects and optional preferences. Report pre-existing defects separately and keep unrelated fixes out of scope. Identify the bug class and check relevant callers for other instances so one fix covers the supported scope. Judge findings by evidence and impact rather than votes or agreement, and reject findings that add code or machinery without a concrete failure path.

        When refining or running a fix-and-review loop, establish relevant test, build and behavior baselines before edits, verify affected behavior after each cohesive fix, and use at most three goal-driven rounds unless the user extends the cap:
        - Round 1 (Correctness and architecture): Review the full scope with the council for bugs, broken invariants, integration issues and wrong abstractions. Fix supported findings yourself, and track fixed, disputed and open findings in the existing plan or brief.
        - Round 2 (Simplification and code reduction): Review the updated diff to shrink code and remove unnecessary complexity, redundant checks, helpers, fallbacks and Round 1 bloat while preserving required behavior and checking Round 1 fixes for regressions. Use one fresh reviewer from your own family, or council only if requested on a large change. Apply simplifications that measurably reduce code size or complexity and re-verify.
        - Round 3 (Final regression sign-off): Run only if Round 2 changed code. Use one fresh reviewer from your own family on changed behavior and open findings only, blocking solely on real regressions or broken invariants and rejecting speculative edge cases, style nitpicks or scope expansion.

        If review fixes start growing the diff meaningfully instead of narrowing it, stop and reassess or check with the user before continuing. Stop earlier on a clean pass or only non-actionable feedback. If actionable findings remain at the cap, explain whether they point to an overly complicated approach and recommend simplifying it, or state the unresolved blocker. If asked to continue past the cap, keep follow-up passes to one reviewer from your own family scoped to changed lines and real regressions.

        Report independent reviewers' actual verdicts, useful disagreements, rounds, accepted and rejected findings with reasons, verification gaps and commits. Disclose absent independent review or unresolved concerns without implying approval. For changes, each reviewer rates the size of the win and the risk of shipping the current diff as is separately as high, medium or low, and says whether the added complexity is worth it. Score anything else only when requested, defining the rubric first and supporting ratings with evidence.
      '';
      # Adapted from https://github.com/mattpocock/skills/blob/a496f5513d4a4cf889bc48e189e579f4b0bdf6aa/skills/engineering/diagnosing-bugs/SKILL.md
      diagnosing-bugs = ''
        ---
        name: diagnosing-bugs
        description: "Use when investigating a difficult bug, intermittent failure or performance regression."
        ---
        Establish the exact symptom and inspect relevant changes. Build and run a reproduction before relying on it, preferring existing commands, trace replay, differential checks or bisection. Confirm it detects the reported symptom, minimize without losing the failure and increase reproduction frequency for intermittent bugs. Measure performance baselines before edits.

        Rank causes with falsifiable predictions. Compare custom integrations with the supported upstream path before attributing a shared failure to custom code. Change one variable at a time and use targeted diagnostics to distinguish causes. If reproduction is unavailable, report attempts and limits, then continue with evidence.

        For timing or lifecycle failures, trace the actual state transitions and identify which transition violates the intended behavior.

        Apply an authorized fix and check the reproduction and original workflow. Redact secrets, remove temporary instrumentation and report the cause, observed results and remaining uncertainty.
      '';
      remember-correction = ''
        ---
        name: remember-correction
        description: "Use after a recurring correction or a durable preference, or when the user asks to remember one."
        ---
        Record durable preferences rather than one-off details. Identify the cause and narrowest prevention. Prefer structural fixes, settings or existing checks over instructions. When a rule already covers the case, it failed to be followed, so make that rule clearer or shorter instead of restating it elsewhere. Write general rules rather than tool- or incident-specific ones, and keep the always-loaded instructions from growing by tightening or removing nearby text. Do not expand the task without authorization.

        Update shared instructions, provider-specific instructions or inline skills, keeping general preferences in Global, provider-only rules in that provider's instructions, project invariants in Projects, nixconf and host rules in the `nixconf` skill and situational guidance in skills. Follow configuration validation and commit rules.
      '';
      # The pool serves its thread API only through the public origin, which every host reaches, including the proxy host.
      thread-history = ''
        ---
        name: thread-history
        description: "Use when I ask about earlier threads or past work whose thread isn't reachable, such as one from a host that is offline."
        ---
        CLIProxyAPI logs the requests sent through it, so the threads of every pool member, mine included, can be searched and read from any host. The log only covers requests since prompt logging began on 2026-12-12. Authenticate with the pool's management key from `${managementKey}` as shown below and never print it.

        Search with `curl -sG ${publicOrigin}/proxy/api/threads -H "Authorization: Bearer $(cat ${managementKey})" --data-urlencode 'q=words "exact phrase"'`. A match contains every word and quoted phrase, and words also match their other English forms. Results come best match first as top-level threads with subagents, searches and earlier sessions grouped under them. Each has an `id`, the member it belongs to, title, app, model, project, last update and snippet, plus `match` when one of its child threads matched. My threads are under the member `Grey`. Pass a non-empty `next` back as `cursor` for more results.

        Read a thread as Markdown with `curl -sG ${publicOrigin}/proxy/api/thread -H "Authorization: Bearer $(cat ${managementKey})" --data-urlencode id=ID`. It shows what the member and the assistant wrote, one line per group of steps between them and its child threads by ID and title. When it ends with a cursor, pass it as `cursor` to read on. A missing or wrong key answers 404 like an unknown path, and repeated wrong keys ban the host's address for 30 minutes.
      '';
    };
  };
}
