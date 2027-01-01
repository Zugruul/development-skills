// herdr-graph.js -- the OpenCode side of hooks/hooks.json. OpenCode runs no command hooks: it
// loads JavaScript plugins. This one turns its events into the same calls of the plugin's bash
// scripts, so all the rules stay in the scripts.
//
//   OpenCode                          Claude Code and Codex hook      script
//   session.idle                      Stop                            hook.sh stop, then await.sh
//   chat.message                      UserPromptSubmit                hook.sh prompt
//   question.asked                    PreToolUse (question tool)      hook.sh ask
//   question.replied, .rejected       PostToolUse                     hook.sh ask-done
//   permission.asked                  PermissionRequest               hook.sh permission
//   (none)                            PermissionDenied                hook.sh denied: OpenCode has no event for a refused action
//   session.error                     StopFailure                     hook.sh stop-failure
//   experimental.session.compacting   PreCompact                      resume.sh --hook pre-compact
//   session.created                   SessionStart (startup)          resume.sh --hook session-start
//   session.compacted                 SessionStart (compact)          resume.sh --hook session-start
//   tool.execute.before               PreToolUse (data rules guard)   data-rules.sh guard --client opencode
//                                     PreToolUse (shell tools)        hook.sh send --client opencode
//   (plugin load, with a profile)     SessionStart (data rules)       data-rules.sh verify --self
//
// The data rules guard runs in every session, also outside Herdr: it denies a call to a marked vendor
// and a write to the rule file (references/data-rules.md). It throws, so OpenCode does not run the
// tool. Every other hook acts only inside a Herdr pane. hook.sh send denies a foreground wait in the
// orchestrator's chat the same way (exit 2). To start no process for a harmless call, this file asks it only
// when the command names herdr or a word of scripts/src/wait-words or server-words, the lists that hook.sh
// reads too. It also denies, for a lane agent too, a server that is not in the graph panel.
//
// The waiter (await.sh) runs beside the chat; when it ends with an event, the plugin sends the
// message through OpenCode's own API, so nothing is typed into the input box.
// Install: ./install-skills.sh opencode (it links this file into OpenCode's plugins folder).
// OpenCode calls every export as a plugin: keep exactly one.
import { spawn } from "node:child_process"
import { readFileSync, realpathSync } from "node:fs"
import { dirname, join } from "node:path"
import { fileURLToPath } from "node:url"

export const HerdrGraphEngineering = async ({ client, directory }) => {
  const scripts = join(dirname(realpathSync(fileURLToPath(import.meta.url))), "..", "scripts")

  // the data rules guard: the script decides; exit 2 is a deny, its message the reason
  const guard = {
    "tool.execute.before": async (input, output) => {
      const res = await new Promise((resolve) => {
        const child = spawn("bash", [join(scripts, "data-rules.sh"), "guard", "--client", "opencode"], {
          cwd: directory || process.cwd(),
          env: process.env,
          stdio: ["pipe", "ignore", "pipe"],
        })
        let stderr = ""
        child.stderr.on("data", (d) => (stderr += d))
        child.stdin.on("error", () => {})
        child.on("error", () => resolve({ code: -1, stderr }))
        child.on("close", (code) => resolve({ code, stderr }))
        child.stdin.end(JSON.stringify({ session_id: input?.sessionID, tool_name: input?.tool, tool_input: output?.args ?? {} }))
      })
      if (res.code === 2) throw new Error(res.stderr.trim() || "DENIED by data rules")
    },
  }
  // a lane agent the engine started with a data rules profile checks it in its own env, once, at
  // load (the SessionStart hook of Claude Code and Codex): the script writes only its verify file
  if (process.env.HERDR_GRAPH_PROFILE && process.env.HERDR_GRAPH_VERIFY_FILE) {
    await new Promise((resolve) => {
      const child = spawn("bash", [join(scripts, "data-rules.sh"), "verify", "--self"], {
        cwd: directory || process.cwd(),
        env: process.env,
        stdio: ["ignore", "ignore", "ignore"],
      })
      child.on("error", () => resolve())
      child.on("close", () => resolve())
    })
  }
  if (!process.env.HERDR_PANE_ID) return guard

  const own = new Set() // texts this plugin sent: they are no message of the user's
  const continued = new Set() // sessions whose current turn a stop decision started
  const failed = new Set() // sessions whose turn ended in an error: its idle event is no turn end
  const subagent = new Map()
  const chats = new Map() // session -> {agent, model} of the user's latest message
  let waiter = null

  const start = (script, args, input) => {
    const child = spawn("bash", [join(scripts, script), ...args], {
      cwd: directory || process.cwd(),
      env: process.env,
      stdio: ["pipe", "pipe", "pipe"],
    })
    let stdout = ""
    let stderr = ""
    child.stdout.on("data", (d) => (stdout += d))
    child.stderr.on("data", (d) => (stderr += d))
    child.stdin.on("error", () => {})
    child.stdin.end(JSON.stringify(input))
    const done = new Promise((resolve) => {
      child.on("error", () => resolve({ code: -1, stdout, stderr }))
      child.on("close", (code) => resolve({ code, stdout, stderr }))
    })
    return { child, done }
  }
  const run = (script, args, input) => start(script, args, input).done
  const hook = async (event, input) => parse((await run("hook.sh", [event], input)).stdout)
  const parse = (text) => {
    try {
      return JSON.parse(text)
    } catch {
      return null
    }
  }

  // read on each call: an update can change the list while this client runs
  const needsLook = (command) =>
    ["wait-words", "server-words"].some((list) => {
      try {
        return readFileSync(join(scripts, "src", list), "utf8").split("\n").some((w) => w && command.includes(w))
      } catch {
        return false
      }
    })

  const isSubagent = async (id) => {
    if (!subagent.has(id)) {
      const res = await client.session.get({ path: { id } })
      subagent.set(id, Boolean(res?.data?.parentID))
    }
    return subagent.get(id)
  }

  const lastMessage = async (id) => {
    const res = await client.session.messages({ path: { id } })
    const last = (res?.data ?? []).filter((m) => m.info?.role === "assistant").pop()
    return (last?.parts ?? [])
      .filter((p) => p.type === "text")
      .map((p) => p.text)
      .join("\n")
  }

  const body = (id, text, extra) => ({
    path: { id },
    body: { ...chats.get(id), ...extra, parts: [{ type: "text", text, ...(extra?.noReply ? { synthetic: true } : {}) }] },
  })
  const send = async (id, text) => {
    own.add(text)
    await client.session.promptAsync(body(id, text))
  }

  // One waiter at a time: a newer one takes over, as await.sh itself does.
  const stopWaiter = () => {
    waiter?.kill()
    waiter = null
  }
  const arm = (id) => {
    stopWaiter()
    const { child, done } = start("await.sh", ["--hook", "--client", "opencode"], {})
    waiter = child
    done.then(async ({ code, stderr }) => {
      if (waiter === child) waiter = null
      if (code === 2 && stderr.trim()) await send(id, stderr.trim()).catch(() => {})
    })
  }
  process.once("exit", stopWaiter)

  const onEvent = async ({ type, properties: p = {} }) => {
    const id = p.sessionID
    switch (type) {
      case "session.idle": {
        if (await isSubagent(id)) return
        if (failed.delete(id)) return
        const active = continued.delete(id)
        const out = await hook("stop", { session_id: id, stop_hook_active: active, last_assistant_message: await lastMessage(id) })
        if (out?.decision === "block" && out.reason) {
          continued.add(id)
          await send(id, out.reason)
          return
        }
        arm(id)
        return
      }
      case "session.error": {
        const error = p.error ?? {}
        if (!id || error.name === "MessageAbortedError" || (await isSubagent(id))) return
        failed.add(id)
        await hook("stop-failure", { session_id: id, error: error.data?.message || error.name || "unknown error" })
        return
      }
      // a subagent's question or permission also stops the agent, so these count for any session
      case "question.asked":
        await hook("ask", { session_id: id, tool_name: "question", tool_input: { questions: p.questions ?? [] } })
        return
      case "question.replied":
      case "question.rejected":
        // a rejected question has no answers: hook.sh takes it for no answer
        await hook("ask-done", { session_id: id, tool_name: "question", tool_response: { answers: p.answers ?? [] } })
        return
      case "permission.asked": {
        const command = p.metadata?.command || (p.patterns ?? []).join(" ")
        await hook("permission", { session_id: id, tool_name: p.permission, tool_input: { command } })
        return
      }
      case "session.created":
      case "session.compacted": {
        // session.created carries the session as info; it has no sessionID
        const sid = id ?? p.info?.id
        if (!sid || (type === "session.created" ? Boolean(p.info?.parentID) : await isSubagent(sid))) return
        const out = parse((await run("resume.sh", ["--hook", "session-start"], {})).stdout)
        const text = out?.hookSpecificOutput?.additionalContext
        if (!text) return
        own.add(text)
        await client.session.prompt(body(sid, text, { noReply: true }))
      }
    }
  }

  // OpenCode does not wait for one event before it sends the next: keep their order.
  let queue = Promise.resolve()
  const inOrder = (work) => (queue = queue.then(work).catch(() => {}))

  return {
    ...guard,
    "tool.execute.before": async (input, output) => {
      await guard["tool.execute.before"](input, output)
      // what this agent types into another one is no message of the user's
      const command = String(output?.args?.command ?? "")
      if (!needsLook(command) && !command.includes("herdr")) return
      const call = { session_id: input?.sessionID, tool_name: input?.tool, tool_input: output.args }
      // a subagent's wait does not hold the chat
      if (input?.sessionID && (await isSubagent(input.sessionID).catch(() => false))) call.agent_id = input.sessionID
      const res = await run("hook.sh", ["send", "--client", "opencode"], call)
      if (res.code === 2) throw new Error(res.stderr.trim() || "STOPPED by the chat rules")
    },
    event: ({ event }) => inOrder(() => onEvent(event)),
    "chat.message": (input, output) => {
      const text = output.parts
        .filter((p) => p.type === "text")
        .map((p) => p.text)
        .join("\n")
      // Our own message: leave at once. session.prompt returns only after this hook, and the
      // queue may be waiting for that very call, so it must not go through the queue.
      if (own.delete(text)) return
      return inOrder(async () => {
        const id = input.sessionID
        if (await isSubagent(id)) return
        const chat = {}
        if (input.agent) chat.agent = input.agent
        if (input.model) chat.model = input.model
        chats.set(id, chat)
        failed.delete(id)
        const out = await hook("prompt", { session_id: id, prompt: text })
        const context = out?.hookSpecificOutput?.additionalContext
        if (!context) return
        output.parts.push({
          id: `prt_herdrgraph${Date.now().toString(36)}`,
          sessionID: id,
          messageID: output.message.id,
          type: "text",
          text: context,
          synthetic: true,
        })
      })
    },
    "experimental.session.compacting": () =>
      inOrder(async () => {
        await run("resume.sh", ["--hook", "pre-compact"], {})
      }),
    dispose: async () => stopWaiter(),
  }
}
