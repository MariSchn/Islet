extension HookInstaller {
    var piExtension: String {
        """
        // Reports Pi sessions to Islet. Islet writes this file, so changes to it get lost.
        import { execFileSync } from "node:child_process";
        import { readFile } from "node:fs/promises";
        import { request } from "node:http";
        import { hostname } from "node:os";

        const toolNames = { bash: "Bash", read: "Read", edit: "Edit", write: "Write", grep: "Grep", find: "Glob" };
        const terminal = process.env.__CFBundleIdentifier ?? process.env.TERM_PROGRAM ?? "";
        const headers = {
          "Authorization": "Bearer \(token)",
          "Content-Type": "application/json",
          "X-Islet-Agent": "\(agent.rawValue)",
          "X-Islet-Host": hostname().split(".")[0],
          "X-Islet-PID": `${process.pid}`,
          "X-Islet-Terminal": terminal === "vscode" && /[Cc]ursor/.test(process.env.VSCODE_GIT_ASKPASS_MAIN) ? "cursor" : terminal,
          "X-Islet-Tmux": process.env.TMUX ?? "",
          "X-Islet-Tmux-Pane": process.env.TMUX_PANE ?? "",
        };

        // On a shared Linux machine, someone else could be listening on the port.
        async function isOwnListener() {
          const sockets = await readFile("/proc/net/tcp", "utf8").catch(() => undefined);
          if (sockets === undefined) return true;
          const listener = sockets.split("\\n").map((line) => line.trim().split(/\\s+/))
            .find(([, address, , state]) => ["0100007F:\(hexPort)", "00000000:\(hexPort)"].includes(address) && state === "0A");
          return listener?.[7] === `${process.getuid()}`;
        }

        // Not fetch: Pi sends that through the configured proxy, and this must stay on this machine.
        async function post(path, body) {
          if (!await isOwnListener()) return;
          await new Promise((resolve) => {
            request({ host: "127.0.0.1", port: \(port), path, method: "POST", headers, agent: false, timeout: 2000 }, (response) => response.resume())
              .on("timeout", function () { this.destroy(); })
              .on("error", () => {})
              .on("close", resolve)
              .end(body);
          });
        }

        export default function (pi) {
          // T3 Code predicts the next prompt in a hidden copy of the session.
          if (process.env.T3_PI_CACHE_SESSION_ID) return;
          let queue = Promise.resolve();
          let input;
          let failure;
          let isAsking = false;
          const calls = new Map();

          function enqueue(ctx, path, body, makeDetails) {
            if (!ctx.hasUI) return;
            const fields = { session_id: ctx.sessionManager.getSessionId(), ...body };
            queue = queue.then(async () => post(path, JSON.stringify({ ...fields, ...await makeDetails?.() }))).catch(() => {});
            return queue;
          }

          function send(ctx, event, fields) {
            return enqueue(ctx, "\(HookServer.hookPath)", { hook_event_name: event, cwd: ctx.cwd, ...fields });
          }

          function sendStatus(ctx) {
            const { cwd } = ctx;
            const cost = ctx.sessionManager.getEntries().reduce((sum, entry) => sum + ((entry.message ?? entry).usage?.cost.total ?? 0), 0);
            enqueue(ctx, "\(HookServer.statusLinePath)", {
              session_name: ctx.sessionManager.getSessionName(),
              model: { display_name: ctx.model?.name },
              effort: { level: ctx.thinkingLevel },
              context_window: { used_percentage: ctx.getContextUsage()?.percent },
              cost: { total_cost_usd: cost || undefined },
            }, async () => {
              const { stdout } = await pi.exec("git", ["branch", "--show-current"], { cwd, timeout: 2000 });
              return { branch: stdout.trim() };
            });
          }

          pi.on("session_start", (event, ctx) => {
            if (!ctx.hasUI) return;
            const tty = execFileSync("ps", ["-o", "tty=", "-p", `${process.pid}`], { encoding: "utf8" }).trim();
            if (!tty.startsWith("?")) headers["X-Islet-TTY"] = `/dev/${tty}`;
          });
          pi.on("session_shutdown", (event, ctx) => {
            if (event.reason === "reload") return;
            return Promise.race([send(ctx, "SessionEnd"), new Promise((resolve) => setTimeout(resolve, 2000).unref())]);
          });

          // The prompt as typed; before_agent_start only has it with skills and templates filled in.
          pi.on("input", (event) => { input = event.text; });
          pi.on("before_agent_start", (event, ctx) => {
            if (event.messageType === "user") send(ctx, "UserPromptSubmit", { prompt: input ?? event.prompt });
            sendStatus(ctx);
          });
          pi.on("turn_end", (event, ctx) => {
            failure = event.message.stopReason === "error" ? event.message.errorMessage ?? "" : undefined;
            sendStatus(ctx);
          });
          pi.on("agent_settled", (event, ctx) => {
            if (failure === undefined || event.aborted) send(ctx, "Stop", { interrupted: event.aborted });
            else send(ctx, "StopFailure", { last_assistant_message: failure });
          });

          pi.on("tool_execution_start", (event, ctx) => {
            const call = { tool_name: toolNames[event.toolName] ?? event.toolName, tool_input: { ...event.args, file_path: event.args?.path } };
            calls.set(event.toolCallId, call);
            send(ctx, "PreToolUse", call);
          });
          pi.on("tool_execution_end", (event, ctx) => {
            send(ctx, event.isError ? "PostToolUseFailure" : "PostToolUse", calls.get(event.toolCallId));
            calls.delete(event.toolCallId);
          });

          // Prompts while Pi is idle come from commands the user just ran.
          pi.on("ui_prompt_start", (event, ctx) => {
            if (ctx.isIdle()) return;
            isAsking = true;
            send(ctx, "Notification", { notification_type: "elicitation_dialog", message: event.title?.replace(/\\s+/g, " ") });
          });
          pi.on("ui_prompt_end", (event, ctx) => {
            if (isAsking) send(ctx, "ElicitationResult");
            isAsking = false;
          });

          pi.on("model_select", (event, ctx) => sendStatus(ctx));
          pi.on("thinking_level_select", (event, ctx) => sendStatus(ctx));
          pi.on("session_info_changed", (event, ctx) => sendStatus(ctx));
        }

        """
    }
}
