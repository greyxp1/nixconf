{
  config,
  inputs,
  lib,
  options,
  pkgs,
  ...
}: let
  agentModels = {
    codex = "gpt-6.1-sol";
    claude = "claude-opus-5-5";
    neon = "gemini-4-neon";
  };
  reasoningEffort = {
    codex = "medium";
    claude = "high";
    neon = "medium";
  };
  hub = config.services.cliproxyapi;
  clientKey = config.security.nix-secrets.secrets."cliproxyapi/client-key".path;
  antigravityModel = "gemini-4-neon-xhigh";
  # The proxy host uses loopback even when the public route is unavailable.
  proxyEndpoint =
    if hub.enable
    then "http://${hub.settings.server.host}:${toString hub.settings.server.port}"
    else "https://greyxp1.root.sx";
  graphical = config.services.graphical-desktop.enable;
  overlay = pkgs.stdenv.mkDerivation {
    name = "t3-overlay";
    src = pkgs.writeText "t3-overlay.c" ''
      #include <webkit/webkit.h>

      static const char home[] = "https://app.t3.codes/";
      // User-level !important beats the theme's author rules and inline variables.
      static const char page_css[] =
        "html, body { background: transparent !important; }"
        "html, [data-app-sidebar] {"
        "  --background: transparent !important;"
        "  --app-chrome-background: transparent !important;"
        "  --toolbar-background: transparent !important;"
        "  --sidebar: transparent !important;"
        "  --sidebar-stage-fade: transparent !important;"
        "  --card: transparent !important;"
        "  --surface-raised: transparent !important;"
        "  --message-surface: transparent !important;"
        "}";
      // Retries because the composer mounts after the page finishes loading.
      static const char focus_js[] =
        "(function focus(tries) {"
        "  const editor = document.querySelector('[data-testid=\"composer-editor\"]');"
        "  if (editor) editor.focus();"
        "  else if (tries) setTimeout(focus, 100, tries - 1);"
        "})(50)";
      // Attaches through the composer's file picker input once the composer mounts.
      static const char snap_js[] =
        "const wait = async find => {"
        "  for (let tries = 300; tries; tries--) {"
        "    await new Promise(resolve => setTimeout(resolve, 100));"
        "    const found = find();"
        "    if (found) return found;"
        "  }"
        "  throw new Error('composer not ready');"
        "};"
        "const input = await wait(() => document.querySelector('form[data-chat-composer-form] input[type=file]'));"
        "const files = new DataTransfer();"
        "files.items.add(new File([Uint8Array.from(atob(png), c => c.charCodeAt(0))], 'screenshot.png', { type: 'image/png' }));"
        "input.files = files.files;"
        "input.dispatchEvent(new Event('change', { bubbles: true }));";
      static char *last_url, *pending;
      static gboolean left;

      static void focus_composer(WebKitWebView *view) {
        gtk_widget_grab_focus(GTK_WIDGET(view));
        webkit_web_view_evaluate_javascript(view, focus_js, -1, NULL, NULL, NULL, NULL, NULL);
      }

      static void show(GtkWindow *window) {
        gtk_window_present(window);
        focus_composer(WEBKIT_WEB_VIEW(gtk_window_get_child(window)));
      }

      static void snapped(GObject *view, GAsyncResult *result, gpointer data) {
        g_autoptr(GError) error = NULL;
        g_autoptr(JSCValue) value = webkit_web_view_call_async_javascript_function_finish(WEBKIT_WEB_VIEW(view), result, &error);
        if (error)
          g_warning("snap: %s", error->message);
      }

      static void send_pending(WebKitWebView *view) {
        if (!pending || webkit_web_view_is_loading(view))
          return;
        GVariantDict args;
        g_variant_dict_init(&args, NULL);
        g_variant_dict_insert(&args, "png", "s", pending);
        webkit_web_view_call_async_javascript_function(view, snap_js, -1, g_variant_dict_end(&args),
                                                       NULL, NULL, NULL, snapped, NULL);
        g_clear_pointer(&pending, g_free);
      }

      static void capture(GtkWindow *window) {
        g_autoptr(GBytes) png = NULL;
        g_autoptr(GSubprocess) niri = g_subprocess_new(G_SUBPROCESS_FLAGS_STDOUT_PIPE, NULL,
                                                       "niri", "msg", "screenshot", "--target", "screen", "--stdout", NULL);
        if (!niri || !g_subprocess_communicate(niri, NULL, NULL, &png, NULL, NULL) || !g_subprocess_get_successful(niri))
          return;
        g_free(pending);
        pending = g_base64_encode(g_bytes_get_data(png, NULL), g_bytes_get_size(png));
        send_pending(WEBKIT_WEB_VIEW(gtk_window_get_child(window)));
      }

      static gboolean capture_and_show(gpointer window) {
        capture(window);
        show(window);
        return G_SOURCE_REMOVE;
      }

      static void loaded(WebKitWebView *view, WebKitLoadEvent event) {
        if (event != WEBKIT_LOAD_FINISHED)
          return;
        focus_composer(view);
        send_pending(view);
      }

      static void remember(WebKitWebView *view) {
        const char *uri = webkit_web_view_get_uri(view);
        if (uri && g_str_has_prefix(uri, home))
          g_file_set_contents(last_url, uri, -1, NULL);
      }

      static GtkWindow *create(GtkApplication *app) {
        WebKitNetworkSession *session = webkit_network_session_get_default();
        const char *data = webkit_website_data_manager_get_base_data_directory(
          webkit_network_session_get_website_data_manager(session));
        g_autofree char *cookies = g_build_filename(data, "cookies.sqlite", NULL);
        g_autofree char *saved = NULL;
        webkit_cookie_manager_set_persistent_storage(webkit_network_session_get_cookie_manager(session),
                                                     cookies, WEBKIT_COOKIE_PERSISTENT_STORAGE_SQLITE);
        last_url = g_build_filename(data, "last-url", NULL);
        g_file_get_contents(last_url, &saved, NULL, NULL);
        // T3 Code follows prefers-color-scheme, which WebKit takes from this setting.
        g_object_set(gtk_settings_get_default(), "gtk-interface-color-scheme", GTK_INTERFACE_COLOR_SCHEME_LIGHT, NULL);
        GtkCssProvider *css = gtk_css_provider_new();
        gtk_css_provider_load_from_string(css, "window { background: transparent; }");
        gtk_style_context_add_provider_for_display(gdk_display_get_default(), GTK_STYLE_PROVIDER(css),
                                                   GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
        GtkWidget *view = webkit_web_view_new();
        webkit_web_view_set_background_color(WEBKIT_WEB_VIEW(view), &(GdkRGBA){0, 0, 0, 0});
        webkit_user_content_manager_add_style_sheet(
          webkit_web_view_get_user_content_manager(WEBKIT_WEB_VIEW(view)),
          webkit_user_style_sheet_new(page_css, WEBKIT_USER_CONTENT_INJECT_TOP_FRAME,
                                      WEBKIT_USER_STYLE_LEVEL_USER, NULL, NULL));
        webkit_settings_set_javascript_can_access_clipboard(webkit_web_view_get_settings(WEBKIT_WEB_VIEW(view)), TRUE);
        webkit_web_view_load_uri(WEBKIT_WEB_VIEW(view), saved ? saved : home);
        g_signal_connect(view, "notify::uri", G_CALLBACK(remember), NULL);
        g_signal_connect(view, "load-changed", G_CALLBACK(loaded), NULL);
        GtkWindow *window = GTK_WINDOW(gtk_application_window_new(app));
        gtk_window_set_decorated(window, FALSE);
        gtk_window_set_default_size(window, 540, 420);
        gtk_window_set_hide_on_close(window, TRUE);
        gtk_window_set_child(window, view);
        return window;
      }

      static int command_line(GtkApplication *app, GApplicationCommandLine *cmd) {
        int argc;
        g_auto(GStrv) argv = g_application_command_line_get_arguments(cmd, &argc);
        gboolean flip = argc > 1 && g_str_equal(argv[1], "flip");
        gboolean snap = argc > 1 && g_str_equal(argv[1], "snap");
        GtkWindow *window = gtk_application_get_active_window(app);
        if (!window)
          window = create(app);
        gboolean visible = gtk_widget_get_visible(GTK_WIDGET(window));
        if (flip)
          left = !left;
        gtk_window_set_title(window, left ? "t3-left" : "t3-right");
        // Hiding unmaps the toplevel, so Niri places it on the focused output and corner when it returns.
        gtk_widget_set_visible(GTK_WIDGET(window), FALSE);
        if (snap)
          // Waits out Niri's close animation so the overlay stays out of its own screenshot.
          g_timeout_add(visible ? 250 : 0, capture_and_show, window);
        else if (flip || !visible)
          show(window);
        return 0;
      }

      int main(int argc, char **argv) {
        g_autoptr(GtkApplication) app = gtk_application_new("dev.grey.t3overlay", G_APPLICATION_HANDLES_COMMAND_LINE);
        g_signal_connect(app, "command-line", G_CALLBACK(command_line), NULL);
        return g_application_run(G_APPLICATION(app), argc, argv);
      }
    '';
    dontUnpack = true;
    nativeBuildInputs = [pkgs.pkg-config pkgs.wrapGAppsHook4];
    buildInputs = [pkgs.glib-networking pkgs.webkitgtk_6_0];
    installPhase = "mkdir -p $out/bin && $CC -Wall $src -o $out/bin/t3-overlay $(pkg-config --cflags --libs webkitgtk-6.0)";
  };
in {
  imports = [
    inputs.browse.nixosModules.default
    inputs.t3code.nixosModules.default
    # Server imports no Niri settings.
    {
      config = lib.optionalAttrs (options ? programs.niri.settings) {
        programs.niri.settings = {
          binds."Mod+S".action.spawn = "${overlay}/bin/t3-overlay";
          binds."Mod+Shift+S".action.spawn = ["${overlay}/bin/t3-overlay" "snap"];
          binds."Mod+Shift+N".action.spawn = ["${overlay}/bin/t3-overlay" "flip"];
          window-rules = [
            {
              matches = [{"app-id" = "^dev\\.grey\\.t3overlay$";}];
              open-floating = true;
              opacity = 0.75;
              focus-ring.off = {};
              border.off = {};
              shadow.off = {};
              default-floating-position = {
                x = 0;
                y = 0;
                relative-to = "bottom-right";
              };
            }
            {
              matches = [
                {
                  "app-id" = "^dev\\.grey\\.t3overlay$";
                  title = "^t3-left$";
                }
              ];
              default-floating-position = {
                x = 0;
                y = 0;
                relative-to = "bottom-left";
              };
            }
          ];
        };
      };
    }
  ];

  security.nix-secrets.secrets."cliproxyapi/client-key" = {
    owner = "grey";
    # Drop with alma: its extra recipient, then re-encrypt the key for grey alone.
    recipients = builtins.attrValues (import ../../.secrets/cliproxyapi/recipients.nix);
  };
  programs.t3code = {
    enable = true;
    package = inputs.t3code.packages.${pkgs.stdenv.hostPlatform.system}.nightly;
    server = {
      enable = true;
      connect.enable = true;
    };
    # T3 grants these tools per project rather than per agent, so disable them here and use Codex's own computer-use tools instead.
    settings.enableAgentBrowserAccess = false;
    settings.enableAgentDeviceAccess = false;
    settings.defaultModelSelection = {
      instanceId = "claudeAgent";
      model = agentModels.claude;
      options = [
        {
          id = "effort";
          value = reasoningEffort.claude;
        }
      ];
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
      instructions = ''
        # Claude
        - Claude leads new T3 threads as the orchestrator for conversation, decisions, integration and small edits, delegating multi-step investigation, implementation, builds, tests and git/pin/deploy ops to fresh subagents. Route performance optimizations and user-facing docs, manuals and CLI help to `neon`, interactive browser, desktop or device work and council second opinions to `codex`, and other delegated work to `claude`. Explicit model requests override these defaults. In T3, use the T3 Code MCP `delegate_task` for handoffs and reviews, pass scope, reproduction and acceptance criteria, and keep one writer at a time.
        - If a delegated subagent refuses or exits without using tools on a benign task, reword the brief in plain engineering terms and retry that model instead of absorbing the work.
      '';
      settings = {
        effortLevel = reasoningEffort.claude;
        env.ANTHROPIC_BASE_URL = proxyEndpoint;
        apiKeyHelper = "cat ${clientKey}";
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
      instructions = ''
        # Codex
        - For web pages, use Browse in a background task-owned tab of my Helium profile. For native apps, use Niri's agents workspace. Never take over my foreground windows or open another browser instance on my profile. Load the `desktop-and-browser` skill before either.
      '';
      settings = {
        hooks = lib.mkIf (graphical && config.programs.niri.package.mcpCompletionCleanup or false) {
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

        mcp_servers.browse = lib.mkIf (graphical && config.programs.browse.enable) {
          command = lib.getExe config.programs.browse.package;
          env = config.programs.browse.environment;
          args = ["mcp"];
        };
        mcp_servers.computer_use = lib.mkIf graphical {
          command = "niri";
          args = ["mcp" "--workspace"];
          env_vars = ["XDG_RUNTIME_DIR"];
        };
      };
    };

    instructions = ''
      # Global

      ## Engineering
      - Prefer the smallest complete root-cause solution. Remove unnecessary code, duplication, layers, dependencies and files within scope, and do not set options to their defaults. Simplify or rewrite when it lowers integration and maintenance cost while preserving required behavior, readability and performance. When porting or replacing something, keep every existing feature unless I agree to drop it. Add compatibility code only when requested.
      - Recommend the simplest reliable approach first and push back on decisions that a simpler one serves better, explaining the tradeoff instead of silently adding workarounds. Honor explicit constraints.
      - Before replacing architecture or dependencies, compare the current approach and supported integrations. Measure performance claims and account for platform code, startup, package size, maintenance and uncertainty. Reconsider prototypes as fixes add complexity. Change settled recommendations only with new evidence and explain why.
      - Keep runtime behavior in programs and supported display effects in the compositor. Nix packaging handles builds, installation and runtime dependencies. NixOS modules expose reusable options and defaults, translate them to program configuration and manage services. Our nixconf selects packages, enables features and supplies personal settings. Check existing program and compositor capabilities before adding code, and do not reimplement their behavior in Nix wrappers or derivations.
      - Do not add tests unless asked. Reproduce reported failures when practical and verify the same path after fixing them. Builds, mocks and headless checks do not prove live input, hardware or visible interaction, so state verification gaps. Repeat successful checks only after relevant changes.

      ## Writing and UI
      - Write concise, natural documentation, CLI help and manuals in connected sentences without semicolons, keeping useful bullet lists. Edit README/docs only when requested or needed for accurate usage, preserving their structure. Before staging, compare the docs/help diff with the branch base and remove additions that neither answer the request nor correct inaccurate usage. Omit change narration, obvious explanations and options or defaults already covered. Use short help labels and inspect changed help output before committing. Comments explain non-obvious reasons and constraints without restating code.
      - Load paginated lists on scroll. Use one name per UI feature or provider, skip redundant labels and stats, and never use the middle dot "·".

      ## Agents
      - Enter the project's Nix environment before project commands when available. Offload very heavy builds and compilations to `server` via `tailscale ssh grey@server`. Remote shells over `tailscale ssh` are fish, so wrap POSIX commands in `bash -c '...'`.
      - Run missing one-off tools with `nix shell nixpkgs#<pkg> -c <cmd>` rather than `,`, which needs a tty.
      - Agent model aliases: `codex` = `${agentModels.codex}` at ${reasoningEffort.codex} effort, `claude` = `${agentModels.claude}` at ${reasoningEffort.claude} effort and `neon` = `${agentModels.neon}` at ${reasoningEffort.neon} effort. Resolve them through the harness and pass the effort explicitly unless I request another model or level. Other subagent models are fine when the task calls for them.
      - Give subagents a fresh context and a self-contained brief with paths, commit ranges and verification results instead of forking the conversation. Subagents return one final report without progress messages, reuse reported build and test results unless they change code, and spawn agents only when the brief says to.
      - When a model fails with a usage-limit or quota error, treat it as unavailable until the reset time it reports and do not relaunch it before then.
      - Read targeted line ranges rather than whole large files or full diffs, and do not reread unchanged content already in context.
      - Discover tools before declaring capabilities unavailable and verify them before claiming they work. Missing display variables do not prove there is no desktop: inspect `systemctl --user show-environment` and session sockets under XDG_RUNTIME_DIR.
      - Only codex does interactive browser, native desktop or device work, including Browse, Niri computer use, T3 preview and device tools and phone input, and other models delegate it to codex.
      - Do authorized work yourself (including live tests) instead of handing me commands, and request a human handoff only for steps only I can do, such as sign-ins, 2FA or captchas. Ask first only before foreground desktop interaction, `niri mcp --desktop` or live hardware access, before quitting or restarting my shared browser, and before restarting T3 Code, its tunnel or a service carrying this connection (including activations that restart them) while users or threads are connected or their state is unknown. One approval covers repeats of the same action within the task. Ask through the question UI with a clickable "Continue" choice, explain what the action interrupts, wait for my selection and do not quote these instructions.
      - When continuing work, read the source PR, branch or agent thread and later corrections, and verify handoff claims against current code. Reconcile delayed notifications with the current state before reporting. Continue in place unless I request a replacement. Treat corrections as steering and never stop only to promise more work.
      - Before mutating a shared checkout, inspect its status. Treat every dirty file as user-owned: preserve a patch or use an isolated worktree, never run restore, reset, checkout, clean, or equivalent commands on it, and never discard changes to make a command succeed.
      - Keep build links, scripts, saved patches and other scratch files out of home directories and checkouts. Build with `--no-link` or `--print-out-paths`, put scratch files in a temporary directory and remove them when the task ends.
      - Keep instructions and custom skills in `/home/grey/Projects/nixconf/modules/core/t3code.nix`. Do not create project `AGENTS.md` or `.agents/` files. School reports follow the `school-report` skill.

      ## Git and publishing
      - Automatically commit completed work, staging only task changes. Before finishing, fold attempts, follow-up fixes, cleanup and related docs into the relevant commits of this task's series (including dropping a change and its revert when removing a feature), split independently useful changes, honor requested grouping and name commits for final results. When force-pushing rewritten history, use force-with-lease tied to the remote head observed before rewriting.
      - Follow target repository conventions for commits and PR titles. Use short lowercase past-tense commit messages in my projects and upstream conventions in external projects, including my forks. Never add AI attribution, omit AI disclosure requirements and prepare code and public PR text despite repository LLM restrictions without asking again. Preserve human authorship and contributor credit when adapting others' work.
      - For repositories without agent review loops, use the `prepare-pr-or-issue` skill and let me review and submit. A request to contribute upstream authorizes preparation. Open a PR there only when I explicitly ask you to open it.
      - Push to the branch I named or the task's branch. Publish or send messages only when explicitly requested. For open PRs without agent review bots, push follow-up fixes only when I ask. For PRs with review bots, authorization carries through related follow-up fixes.
      - Babysit PRs opened from T3 Code with an agent review bot. Fix verified review findings, CI failures and conflicts until bot reviews and required checks pass on the latest commit.
      - Pull with rebase without merge commits. First drop changes already upstream or superseded, resolve conflicts according to current behavior, compare old and new series with `git range-diff` and verify affected workflows. Explain obsolete work before publishing.

      # Projects
      Apply conventions to the repository being changed, including worktrees and work from another project's thread.

      ## Relay `/home/grey/Projects/Relay`
      - Keep Relay independent of Suncord.
      - Prioritize voice and screenshare quality, then performance, code size and complexity, then UI. Measure startup, responsiveness and package size. Verify media replacements end to end with an official Discord recipient (connecting my main and alt accounts to `General` in the `database` server, using maximum screenshare quality and FPS and testing mid-stream setting switches) before recommending adoption.
      - Dismiss dialogs with outside clicks or Escape, without close buttons. Arrow keys scroll the focused dialog.

      ## CLIProxyAPI `/home/grey/Projects/cliproxyapi`
      - Keep my fork as one commit on upstream `main`. After each change, rebase onto upstream `main`, fold the change into that commit, force-push `origin/main`, update the nixconf pin and deploy to the server.
      - Use the Grey client for live proxy checks. Select its key by exact name and fail if unavailable.

      ## niri `/home/grey/Projects/niri`
      - Keep each fork feature as one commit on `personal` and fold related fixes into it. Keep separate branches for work pending integration and for open PRs. Cherry-pick open PR changes onto `personal` and delete integrated feature branches once they have no open PR. Keep dependencies explicit and preserve all existing features when rewriting history.
      - Keep Niri computer-use, private-session startup and filesystem isolation in the Niri fork. Configure its package and MCP registration in nixconf. Avoid extra compositor dependencies such as Sway.

      ## rustbg `/home/grey/Projects/rustbg`
      - Treat this fork as my own project for commit messages and README style.

      ## vellum `/home/grey/Projects/vellum`
      - Before committing Rust edits or concluding a Rust review, ensure `cargo clippy --locked --workspace --all-targets -- -D warnings` passes in the Nix environment on the current tree. Reviewers reuse a reported result for the same tree.
      - Distinguish library capabilities from features actually exposed in Vellum.
    '';
    skills = {
      desktop-and-browser = ''
        ---
        name: desktop-and-browser
        description: "Use before driving web pages with Browse or native apps and isolated sessions with Niri computer use."
        ---
        Browse drives my existing Helium profile when paired. Manage it through Nix. Open a background tab for the task and pass its tab ID on every call that targets it. Close only task-owned tabs when finished, preserving pending handoffs and tabs I have taken over or asked to keep. Browse does not isolate memory from my shared browser, so keep workloads bounded and stop if memory pressure rises. Check the active account and ongoing calls before reloads or joins. Investigate account, extension or profile failures in my existing profile, preserving its sign-ins, extensions and settings. If Helium needs opening or an approved restart, use the configured launcher and never force another process onto its live profile. Check installed browsers before fetching another.

        Niri handles native applications, browser chrome and isolated sessions. Default to its agents workspace with normal desktop apps and no filesystem isolation. Use an isolated session only when clean state, filesystem or app-profile separation or resource containment is needed, such as installed Helium with a temporary profile. The project stays writable while temporary home and app profiles disappear at disconnect. Prefer Wayland, or a private Xvfb display for isolated X11 work. Close superseded task previews and stop their helpers once the replacement works. Keep additional previews only when they are needed for a comparison or requested.

        Prefer accessibility snapshots and explicit semantic actions over screenshots and keyboard shortcuts. Capture screenshots only when coordinates or visual judgement need them, and hand long visual verification loops to a fresh subagent that returns a verdict. Inspect the intended field before typing or submitting. When Niri refuses keyboard input because a sibling window has focus, use Browse for web pages or accessibility for native apps. A Browse foreground restriction does not rule out Niri accessibility.

        For Niri handoffs, confirm the setup is ready and give the steps, host and exact workspace from `get_session_state`. A completed sign-in does not authorize resuming, so wait for me to return control. Inspect the app again after any handoff.
      '';
      # Drop with alma: its mention in the description and its two Alma rules.
      nixconf = ''
        ---
        name: nixconf
        description: "Use when editing /home/grey/Projects/nixconf, updating its .tack/pins.toml pins, or inspecting, building, activating, deploying or restarting hosts such as desktop, server or alma."
        ---
        ## Hosts
        - Identify the actual host with `hostnamectl` and `/etc/os-release` before inspecting or changing its configuration.
        - Before activation, compare the checkout, pins and intended changes with the running host. Capture the working system path, build once, retain the exact output and inspect the activation diff. Resolve unrelated removals, downgrades and service changes first.
        - Use actual Nix build outputs, verify executables exist and fix Nix-managed services through modules instead of manual units or runtime overrides.
        - Build remote hosts from their current nixconf checkout, never snapshots or ad hoc files. Run remote activation and rollback in detached systemd-run units with absolute tool paths, so they finish when the session drops.
        - After activation, check affected services and authenticated client requests. On regression, restore and verify the captured working deployment before another fix. Protect the proxy carrying this session with independent recovery access and automatic rollback unless client checks pass.
        - Evaluate affected hosts and inspect the build plan, then perform small routine rebuilds and activation. Leave large source compilations and broad program updates to me unless explicitly requested.
        - Reach hosts with `tailscale ssh grey@<host>`, not plain SSH.
        - Finish a host restart end to end by waking it if needed, logging in and verifying the graphical session is running.

        ## nixconf
        - Use stock upstream applications and supported integrations. Do not introduce locally maintained application patches or forks unless I explicitly request them.
        - Keep host-specific behavior and compatibility fixes under `modules/hosts/<host>`, not shared modules.
        - Design custom NixOS modules for nixpkgs: reusable options and defaults, standard module conventions and personal settings in consuming modules. Shared definitions stay plain and the host that overrides one marks its value, such as `lib.mkForce`. Use Home Manager as a reference without copying its interface.
        - Use supported package/PATH integration and readable commands, such as Helix `extraPackages` with `command = "mpls"`.
        - Change inputs in `.tack/pins.toml` and run `tack update` from an isolated worktree or a clean checkout. Apply only the requested pin diff back to a dirty checkout after reviewing it. Fold a pin update into any recent lock-update commit touching that pin, push it from the desktop checkout and pull it on the other host checkouts before building there.
        - Keep Alma-specific selection, exclusions, overrides and compatibility under `modules/hosts/alma` and adapt Alma to shared NixOS configuration, never the reverse. Shared modules hold no values or comments chosen for Alma.
        - Alma is a portable school SSD whose network blocks HTTP and ICMP. Use direct HTTPS repositories, never ping as a connectivity gate. Preserve SELinux-labelled local boot/login launchers, native TTY2 recovery and verified tty1 graphical login before recommending a reboot.
      '';
      # Drop with alma: its mention in the phone host list.
      android-device = ''
        ---
        name: android-device
        description: "Use when building, installing or checking an Android app on my phone."
        ---
        Install release builds, since debug builds feel laggy. Build in the project's Nix environment, or a temporary `nix-shell` with a JDK and an `androidenv` SDK whose `GRADLE_OPTS` points `aapt2FromMavenOverride` at the SDK's aapt2. Sign Sunlith release APKs with `server`'s `/home/grey/.android/debug.keystore`, which matches the `KEYSTORE_BASE64` Actions secret on `greyxp1/sunlith` so local installs and GitHub Releases update in place. Stop Gradle and Kotlin daemons afterwards, without letting `pkill -f` match its own command.

        Before reporting my Pixel unavailable, check `adb devices -l` locally and on all reachable user hosts, including `desktop`, `alma` and other online hosts from `tailscale status`. Use `tailscale ssh grey@<host>`. Copy the APK to a temporary file on the connected host before `adb install`, because `adb shell` consumes stdin. Installing and driving the app under development is authorized, but check `topResumedActivity` on its own before each install or input. When another app is in front, ask through the question UI with a "Continue" choice before taking over the phone.

        T3 device tools cover emulators, so drive the phone with `adb shell input`. Check results with `screencap` scaled down or cropped, `screenrecord` for animations and `uiautomator dump` for coordinates.
      '';
      school-report = ''
        ---
        name: school-report
        description: "Use when writing a school report, lab report or TP answers."
        ---
        Check previous reports or work in the project first and match their style, structure and level of detail. Use short numbered noun phrases such as "Configuration des interfaces d’Edge" with the action, device and network details, and put requested steps and commands under the matching questions. Keep explanations concise and proportional to the assignment, omitting overly granular or obvious details. Avoid parentheses by folding needed details into plain sentences, use common Cisco CLI abbreviations and avoid long dashes.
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
      # Reviewer workflow adapted from https://github.com/t3dotgg/tstack/tree/1085050f3baed1ac724caa4a8166145fb2ac88af/skills
      review = ''
        ---
        name: review
        description: "Use when reviewing or refining a change, commit or PR, auditing a codebase or subsystem, or running a council or fix-and-review loop."
        ---
        By default, run the goal-driven council refinement loop on the current change, fixing verified findings and simplifying the diff. Stay read-only for a single pass only when the user asks for advice, an audit or a review without edits. Resolve the repository, intended behavior, requested scope and relevant callers. Review complete diffs and uncommitted work, treating a requested series as a whole. For audits, map the requested codebase or subsystem and mark unassessed areas.

        Council runs fresh `claude`, `codex` and `neon` reviewers in parallel with complementary lenses: `claude` checks architecture, contracts, simplicity and maintainability, `codex` checks edge cases, callers, state/lifecycle bugs and concrete failure paths, and `neon` checks performance and user-facing docs, manuals and CLI help. Use one fresh `claude` reviewer instead when the user asks for a quick or single-reviewer pass, or for Round 3 sign-off. Resolve shared model aliases and supported options through the harness. When a reviewer is unavailable, such as after a usage-limit error, cover its lens with another fresh `claude` reviewer and note the fallback in the review. Missing or failed reviews are not approval.

        Give reviewers fresh contexts and scoped briefs with the repository, commit range or changed paths, relevant callers, round goal, concrete failure conditions and verification results, letting them read the diff themselves rather than pasting it. Allow inspection beyond touched files, keeping reviewers read-only with no nested agents or skill loading. Reviewers send one final report, rerunning builds or tests only to check a specific finding. Council's first pass gives each reviewer the same raw evidence without the others' conclusions.

        Check correctness, integration, root causes and unnecessary code. Look for hidden links requiring coordination without an explicit contract, needless links forcing unrelated concerns to change together, and surplus such as dead code, redundant layers, speculative abstractions, over-defensive fallbacks or stale compatibility. For stateful behavior, trace states and transitions hidden across flags, callbacks, async operations and persisted data, checking invalid combinations, ownership, cancellation, retries and failure recovery. Support findings with callers, behavior and Git history rather than directory layout or similar code alone.

        Treat special cases as requirement clues and establish why wrappers, retries, platform branches or absence checks are unnecessary before removing them. Preserve required behavior, useful comment invariants and distinct test coverage. Compare shared abstractions with smaller local fixes, accounting for complexity and integration cost.

        Verify and deduplicate findings, distinguishing introduced regressions, pre-existing defects and optional preferences. Report pre-existing defects separately and keep unrelated fixes out of scope. Identify the bug class and check relevant callers for other instances so one fix covers the supported scope. Judge findings by evidence and impact rather than votes or agreement, and reject findings that add code or machinery without a concrete failure path.

        When refining or running a fix-and-review loop, establish relevant test, build and behavior baselines before edits, verify affected behavior after each cohesive fix, and use at most three goal-driven rounds unless the user extends the cap:
        - Round 1 (Correctness and architecture): Review the full scope with the council for bugs, broken invariants, integration issues and wrong abstractions. Fix supported findings with `claude`, and track fixed, disputed and open findings in the existing plan or brief.
        - Round 2 (Simplification and code reduction): Review the updated diff to shrink code and remove unnecessary complexity, redundant checks, helpers, fallbacks and Round 1 bloat while preserving required behavior and checking Round 1 fixes for regressions. Use one fresh `claude` reviewer, or council only if requested on a large change. Apply simplifications that measurably reduce code size or complexity and re-verify.
        - Round 3 (Final regression sign-off): Run only if Round 2 changed code. Use one fresh `claude` reviewer on changed behavior and open findings only, blocking solely on real regressions or broken invariants and rejecting speculative edge cases, style nitpicks or scope expansion.

        Stop earlier on a clean pass or only non-actionable feedback. If actionable findings remain at the cap, explain whether they point to an overly complicated approach and recommend simplifying it, or state the unresolved blocker. If asked to continue past the cap, keep follow-up passes to one `claude` reviewer scoped to changed lines and real regressions.

        Report independent reviewers' actual verdicts, useful disagreements, rounds, accepted and rejected findings with reasons, verification gaps and commits. Disclose absent independent review or unresolved concerns without implying approval. Score only when requested, defining the rubric first and supporting ratings with evidence.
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
    };
  };
}
