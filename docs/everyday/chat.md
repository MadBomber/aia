# Chat Sessions

Chat mode turns AIA into an interactive conversation in your terminal. The model remembers everything said so far, and you can steer the session as you go with `/` directives: switch models, pull in files, save and restore checkpoints, and more.

## Starting a chat

```bash
aia --chat                              # an empty conversation
aia --chat code_review lib/order.rb     # run a prompt first, then keep talking
aia --chat notes.md todo.md             # no prompt: the files are your first message
git diff | aia --chat                   # no prompt: the piped text is your first message
aia --chat --role tutor --model claude-sonnet-4-5
```

When you start with a prompt ID (or a [pipeline](../prompts/pipelines.md)), AIA runs it as usual, prints the answer, and then drops you into the conversation with that exchange already in context.

## What you'll see

A chat opens with a banner showing the AIA version and the session's setup: the model(s), the libraries in use, how many tools are loaded, which MCP servers connected (or failed), and the crew of robots you can address with `@name`:

```text
       ,      ,        AIA v2.1.0 is Online
       (\____/)
        (_oo_)         Models: claude-sonnet-4-6
         (O)               DB: refreshed 2026-11-01 at 22:28
       __|||__    \)     Libs: ruby_llm v2.1.1, robot_lab v0.6.0, simple_flow v0.4.0, trak_flow v0.2.0, typed_bus v0.0.1
     [/ Tobor \]  /     Tools: 56 tools loaded
    / \_______/ \/        MCP: github(42), brew(14) | FAILED: htm
   /    /___\            Crew: @tobor
  (\   /_____\
     :::     :::
     :::     :::
```

Then the conversation starts:

```text
Entering interactive chat mode...
════════════════════════════════════════════════════════════════════
Follow up (cntl-D or 'exit' to end) #=>
How do I reverse a linked list in Ruby?

AI:
   You can reverse a singly linked list iteratively by walking it once
   and flipping each node's `next` pointer...

────────────────────────────────────────────────────────────────────
Follow up (cntl-D or 'exit' to end) #=>
```

Answers stream in as the model writes them. A spinner shows while AIA is waiting for the first words.

## Ending a chat

Any of these ends the session and prints `Chat session ended.`:

- Type `exit`
- Press ++ctrl+d++
- Press ++enter++ on an **empty line**

Press ++ctrl+c++ to interrupt an active chat. AIA prints `Chat session ended.` and exits with status 0. If the input prompt catches the interrupt, AIA first prints `Chat session interrupted.`

!!! warning "An empty line ends the chat"
    Pressing ++enter++ without typing anything is the same as `exit`. If you hit it by accident, you'll need to start again (your input history is kept, see below).

## Typing input

Each message is a **single line**. Press ++enter++ to send it. For anything longer than a line (code, a log, a document), don't type it in: use `/include FILE`, `/insert FILE` or `/paste` instead (see [Directives in chat](#directives-in-chat)).

The input line supports the usual editing keys (arrows, ++home++, ++end++, ++ctrl+a++, ++ctrl+e++). Press ++up++ and ++down++ to step back through what you typed earlier. AIA keeps your last 50 entries in its history file, so they're still there next session. See [Output, History and Usage](output-and-history.md#chat-input-history).

### Your input is processed like a prompt

Each line you type goes through the same processing as a prompt file before it is sent:

- `$(command)` is replaced by the command's output, and `$VAR` / `${VAR}` by environment variables
- `<%= ... %>` ERB is evaluated
- `<!-- ... -->` comments are removed

```text
Follow up (cntl-D or 'exit' to end) #=>
Here is my git status, what should I commit first? $(git status --short)
```

This is handy, and it also means a stray `$(...)` in your text will run. See [ERB and Shell Expansion](../prompts/erb-and-shell.md).

## Directives in chat

A line that starts with `/` is a **directive**, a command for AIA rather than a message for the model. `/help` lists them all. If you type one AIA doesn't know, it tells you:

```text
Unknown directive: /switch  (use /help to see available directives)
```

When a directive produces output (a file, a web page, your clipboard), AIA shows it and then sends it to the model with a short note saying which directive it came from, so the model can use it. Directives that change settings or only display information (`/model`, `/config`, `/checkpoint`, `/help`, `/cost`) are not sent to the model.

The directives you'll use most in chat:

| Directive | What it does |
|-----------|--------------|
| `/help` | List every directive and its aliases |
| `/model [NAME[,NAME…]]` | Show the current model, or switch to another (see below) |
| `/models [TERMS]` (aliases `/available_models`, `/am`, `/llms`, …) | Search available models |
| `/config [KEY [VALUE]]` (alias `/cfg`) | Show all settings, show one, or change one |
| `/temperature N` (alias `/temp`), `/top_p N` (alias `/topp`) | Change those settings |
| `/include FILE` | Add a file, rendered like a prompt |
| `/insert FILE` (alias `/read`) | Add a file's raw text |
| `/paste` (alias `/clipboard`) | Add the clipboard contents |
| `/webpage URL` (aliases `/web`, `/website`) | Add a web page as Markdown (needs `PUREMD_API_KEY`) |
| `/skills [TERMS]`, `/skill NAME` | List skills, or add one to the conversation ([Roles and Skills](roles-and-skills.md)) |
| `/checkpoint`, `/restore`, `/clear`, `/review`, `/checkpoints` | Manage the conversation (see below) |
| `/compact [--summary]`, `/search QUERY` (alias `/find`) | Shrink the conversation, or find something said earlier ([below](#long-conversations-and-runaway-turns)) |
| `/learn TEXT`, `/learnings`, `/forget N` | Teach the robots something to keep in mind, list it, remove it ([Learnings](#learnings-things-the-robots-should-keep-in-mind)) |
| `/session`, `/new [NAME]` | Show the saved session, or start a new one ([see below](#saving-and-resuming-conversations)) |
| `/tools [FILTER]`, `/mcp`, `/robots`, `/plugins` | Show loaded tools, MCP servers, the active robots, loaded plugins |
| `/cost` | Print this session's token and cost figures as CSV |
| `/say TEXT` | Speak text aloud with your speak command (`say` by default) |
| `/ruby CODE` (alias `/rb`) | Run Ruby code (only when started with `--allow-ruby-eval`) |

Every directive, with all arguments and aliases, is in the [Directives reference](../reference/directives.md). Directives can also be used inside prompt files; see [Directives](../prompts/directives.md).

## Switching models mid-conversation

```text
/model
```

shows what you're talking to. To switch:

```text
/model claude-sonnet-4-5
/model gpt-4o,gemini-2.5-pro        # switch to several models at once
```

AIA rebuilds the session with the new model, and by default the conversation comes with you. How the conversation is carried over is set by `model_switch_history` in your config file (or `AIA_MODEL_SWITCH_HISTORY`):

| Value | What the new model gets |
|-------|-------------------------|
| `summarize` (default) | The old model writes a summary of the conversation, and the new model starts from that summary. This costs one request for the summary, plus one request per new model to hand it over. |
| `replay` | Every message you sent is re-sent to the new model, one at a time. The most faithful option, but one request per message you typed, per new model. |
| `clean` | Nothing. The new model starts fresh. |

```yaml
model_switch_history: replay
```

`/model` also accepts short aliases such as `sonnet`, `haiku`, `gpt4o`, `cheap` or `fast`, and any you define under `model_aliases` in your config file:

```yaml
model_aliases:
  writer: claude-sonnet-4-5
```

Only an exact alias is replaced, so a full model name is never changed.

When a switch carries history over, AIA tells you: `Switching to claude-sonnet-4-5 (conversation: summarize)...`

## Checkpoints: undo for conversations

Checkpoints let you save the conversation at a point and come back to it, which is useful for exploring a "what if" without polluting the main thread.

```text
/checkpoint before_refactor
Checkpoint 'before_refactor' created at position 6.

...try an approach, decide you don't like it...

/restore before_refactor
Context restored to checkpoint 'before_refactor' (position 6).
```

| Directive | Effect |
|-----------|--------|
| `/checkpoint [NAME]` (aliases `/ckp`, `/cp`) | Save the conversation. Without a name, checkpoints are numbered `1`, `2`, … |
| `/restore [NAME]` | Go back to a checkpoint. Without a name, goes back to the second most recent checkpoint (you need at least two; the automatic `pre-compact` checkpoint doesn't count). Checkpoints made after that point are discarded. |
| `/checkpoints` (alias `/checkpoints_list`) | List your checkpoints |
| `/review` (alias `/context`) | Show the conversation so far, with checkpoint markers and how much of the context window it fills |
| `/clear` | Forget the conversation but keep the system prompt (role, skills). Also deletes all checkpoints |
| `/clear --all` | Forget everything, including the system prompt and checkpoints |

Checkpoints live in memory and disappear when the chat ends, unless the chat is saved as a session. A saved session keeps its checkpoints, so `/restore` works after you resume it (see below).

## Saving and resuming conversations

A chat is lost when AIA exits, unless you give it a session name. With `--session NAME`, AIA saves the conversation after every answer and every directive (so `/compact`, `/restore`, `/learn` and `/forget` are saved too), and the next `--session NAME` picks it up where you left off:

```bash
aia --chat --session refactor          # starts the session, or continues it if it exists
aia --chat --resume                    # continue the most recently saved session
aia --list-sessions                    # list saved sessions and exit
```

Starting a new session prints `Started session 'refactor' (/Users/you/.config/aia/sessions/refactor.json)`. Resuming one prints how much came back:

```text
Resumed session 'refactor': 12 message(s) restored (/Users/you/.config/aia/sessions/refactor.json)
```

`--list-sessions` shows each session's name, when it was last saved, how many messages it holds and its model(s):

```text
NAME      UPDATED              MESSAGES  MODELS
refactor  2026-12-01 14:03:11        12  claude-sonnet-4-5
notes     2026-11-28 09:15:40         4  gpt-4o-mini
```

What a session keeps and what it doesn't:

- **The conversation**, including tool calls and their results, for every robot in the crew, plus your [checkpoints](#checkpoints-undo-for-conversations).
- **Not the system prompt.** The role, skills and `--system-prompt` you start with this time are used, and the saved messages are put back behind them. So you can resume a session with a different role.
- **A different model gets the text only.** If a robot now runs a different model or provider than when it was saved, only your messages and its text answers are carried over, as `/model` does, because tool-call formats differ between providers. They are carried as alternating text turns: text the robot wrote before a tool call is joined to its answer, and a question answered only by tool calls is left out. AIA prints a one-line note when this happens; if your last question had no answer, the note quotes it so you can ask it again.
- **Your [learnings](#learnings-things-the-robots-should-keep-in-mind) for this session.** Learnings marked `[this session only]` are saved with the session and come back when you resume it; they are still not written to the learnings file, even when the learnings file cannot be read. A learning you removed with `/forget` before the session was saved stays forgotten.
- **Not the robot guards.** `robot:` settings such as `max_tool_rounds` and the budgets come from your config and command line this time, not from the file.
- **Not the costs.** `/cost` and the token totals start from zero when you resume; the file keeps the conversation, not what it cost.
- **Robots are matched by name.** In an ordinary chat the lead robot is always `Tobor`. Crewmates you added with `/add_recruit` are recruited again with their saved model and role. In a multi-model chat each robot is matched by its model, so a robot whose model is no longer in `--model` is skipped, with a note. A robot that is skipped, or a crewmate that cannot be recruited again (its model is gone, its provider has no key, ...), stays in the session file as it was saved, learnings and checkpoints included (also checkpoints that hold only such robots, which `/checkpoints` does not list), so resuming later with the right `--model` brings it back. `/session` lists such robots. They are dropped once a robot of the same name joins the chat, and by `/clear`, which names them. `/new` leaves them in the previous session's file and says so.
- **An unfinished tool round is repaired.** A conversation saved right after a tool-call limit stopped a robot ends in tool calls without results; on resume that last request is dropped, with a note, so the robot accepts your next message.

With a prompt ID or context files, they are sent as a new turn on top of the restored conversation, and then the chat continues:

```bash
aia --chat --session refactor code_review lib/order.rb
```

`--session` and `--resume` need `--chat`; without it AIA stops with `--session and --resume continue a chat; add --chat`. The `--tokens`, `--cost` and `/cost` totals start from zero in a resumed chat: they count this run's requests, not the saved ones.

If the newest session file cannot be read, `--resume` says so in one line on stderr and resumes the newest one it can read. A session file that cannot be read or restored stops `--session` with a one-line error and is left alone.

Three directives work with sessions during a chat:

| Directive | Effect |
|-----------|--------|
| `/session` | Show the session's name and file, the number of messages per robot, the number of checkpoints, when it was last saved, and `NOT SAVED` while saves are failing |
| `/session save NAME` | Save the current conversation, checkpoints and learnings as session NAME, without clearing anything, and keep saving there. The old session's file is left as it was last saved |
| `/new [NAME]` | Start a fresh conversation, saved as session NAME. The old session's file is kept. Without a name, the session is named after the current time (`20261201-140311`). If no session is active, this starts saving from now |

Session names may use letters, digits, `.`, `_` and `-`, start with a letter or digit, and be at most 64 characters. Session files are kept in `~/.config/aia/sessions/` (set `sessions.dir` to use another directory), each next to a `NAME.json.lock` file used while saving. They are readable only by you, and they hold the whole conversation, including tool results, so treat them like the conversation itself. See [Security](../configuration/security.md#what-aia-writes-to-disk).

If a save fails (a full disk, say), AIA prints a warning, repeats it every 5 failed saves, and the chat goes on; `/session` shows `NOT SAVED` until a save succeeds. AIA never overwrites a session file it cannot read, or one that another `aia` changed since it was loaded: then use `/session save NEWNAME` to keep the conversation under a new name. Bytes that are not valid UTF-8 in a message (binary output from a tool) are replaced with U+FFFD in the saved copy.

## Long conversations and runaway turns

A long chat eventually outgrows the model's context window, and a model stuck calling tools can run up a large bill in one turn. The [`robot`](../reference/config-keys.md#robot) settings guard against both. They are off by default:

```bash
aia --chat --auto-compact --max-tool-rounds 25 --cost-budget 1.00
```

- **`--auto-compact`** compresses older turns before a turn once the conversation fills 80% (`robot.compact_threshold`) of the context window. For a local model, set `robot.context_window` to the window it was loaded with.
- **`--max-tool-rounds N`** stops a turn after N tool calls. AIA tells you and removes the stopped turn (your last message and the unfinished tool calls, which would make the next request fail) from that robot's conversation, keeping everything before it. Ask again if you still need the answer:

  ```text
  Tobor: Tool-call limit reached (Circuit breaker triggered: 26 tool calls exceeded max_tool_rounds (25)). The stopped turn (the last message Tobor was given and its unfinished tool calls) was removed from its conversation; the rest is kept. Ask again if you still need an answer.
  ```

- **`--token-budget N`** and **`--cost-budget DOLLARS`** cap what each robot may use. The answer that crosses a budget is still shown and counted, except inside a multi-model chat turn or a special mode, where robot_lab replaces it with its error. Then AIA shows what was used and the session stays open; that robot refuses further requests:

  ```text
  Tobor: Cost budget reached: $1.0213 spent of $1.0000. Raise robot.cost_budget with /config, then /model to rebuild the crew.
  ```

These apply to every robot in the session: the chief, `@name` crewmates, recruits, `/spawn` specialists and the robots of the special modes, each with its own count. `/config robot.max_tool_rounds 10` changes the setting for robots built from then on, and AIA says so; robots already in the conversation keep theirs, because robot_lab cannot change them on a running robot. `/config robot.cost_budget none` removes a limit. `/model` rebuilds the crew with the new settings and carries the conversation over; if the old chief has no budget left to summarize it, the messages are carried over as they were.

When auto-compaction removes messages, AIA says so after the answer, so you know the model no longer has them:

```text
Tobor: conversation compacted automatically to fit the context window (31 → 18 messages, ~104,200 → ~61,900 tokens). Older, less relevant turns are gone.
```

In a one-shot run this line goes to stderr, so piped output is unaffected.

### Checking and shrinking the context yourself

`/review` shows how full the context is:

```text
Total messages: 31
Context use: ~104,200 tokens (81% of a 128,000-token window)
```

The estimate is message characters / 4, the same one auto-compaction uses. The window comes from `robot.context_window` when you set it, otherwise from the model registry; for a model the registry doesn't know, only the tokens are shown.

`/compact` shrinks the conversation now, without waiting for the threshold:

```text
/compact
Compacted the conversation by relevance.
  Tobor: 31 → 19 messages, ~104,200 → ~58,700 tokens
/restore pre-compact undoes this.
```

By default it keeps the last three exchanges and the earlier messages on the same subject, condenses the ones that are only partly related into a sentence or two, and drops the rest. `/compact --summary` goes further and replaces the whole conversation with one summary written for the model: your goals, decisions, constraints and preferences, file paths and names, open questions and next steps. Words after the directive tell the summary what to keep in view: `/compact --summary the payment API`. It acts on every robot in the session. The summaries are written by a separate short-lived robot on your first model, with no tools, so those requests don't become part of the conversation.

Before compacting, AIA saves a checkpoint named `pre-compact`; `/restore pre-compact` brings the full conversation back. Each `/compact` replaces the previous `pre-compact` checkpoint. A short conversation is left alone, with no checkpoint.

To find something said earlier, `/search` lists the best-matching messages with their position in `/review`:

```text
/search retry backoff
Messages in Tobor's conversation matching "retry backoff" (best first):
  #4 [User] 0.52  What retry backoff should the webhook client use?
  #5 [Assistant] 0.44  Use exponential backoff starting at 500 ms, capped at 30 s, with jitter...
```

Start the query with `@name` to search a crew member's conversation instead of the chief's (an `@word` that names no robot is just part of the query). `/search` matches words (and their stems), not meaning.

## Roles, skills and system prompts in chat

In chat, a `--role` and any `--skill`s go into the **system prompt**, so they shape every answer rather than just the first one. You can also supply system prompt text directly:

```bash
aia --chat --system-prompt "Answer in British English. Be concise."
```

To bring a skill in partway through a conversation, use `/skill NAME`. See [Roles and Skills](roles-and-skills.md).

## Learnings: things the robots should keep in mind

A learning is a short note you teach a robot during a chat, such as "the staging database is read-only" or "answer in metric units". robot_lab adds every learning the robot holds to the front of **every** message it is sent, under a `LEARNINGS FROM PREVIOUS RUNS:` heading. The heading and list are stored with each message, but AIA leaves them out wherever it shows or summarizes the conversation (`/review`, `/search`, `/compact`).

```text
/learn The staging database is read-only; ask before suggesting migrations.
Learned by Tobor: "The staging database is read-only; ask before suggesting ..."

/learn @critic Point out missing tests first.
/learn @crew Answer in metric units.
/learnings
/forget 2
```

| Directive | Effect |
|-----------|--------|
| `/learn TEXT` | Teach the chief. `/learn @name TEXT` teaches one crew member, `/learn @crew TEXT` teaches all of them. A learning already covered by one the robot holds is reported as a duplicate. |
| `/learnings` | List the learnings, numbered, per robot when more than one robot has any, each marked `[saved]` or `[this session only]` |
| `/forget N` | Remove learning `N` from every robot and from the saved file. `/forget all` removes them all. |

**Learnings, roles and skills.** A [role or skill](roles-and-skills.md) is a file you write ahead of time and choose when you start; it goes into the system prompt. A learning is something that comes up during the work, taught with one line, and it can be kept for later sessions. Use a role or skill for standing instructions, and a learning for a fact or correction you don't want to repeat.

**Token cost.** Because the whole list is added to every message, each learning costs its length in input tokens on every turn, for every robot that holds it. Keep learnings short and few. `learnings.max` (20 by default) caps how many are saved.

**Keeping learnings across sessions.** By default learnings last only for the chat; the first `/learn` says so. Turn on saving with `--learnings` or in the config file:

```yaml
learnings:
  enabled: true
  scope: project     # global | project | role
```

AIA then saves each new learning and loads the saved ones into every robot that takes part in the conversation (the chief, the models of a multi-model chat, and recruits) when it starts, with a line such as `Loaded 3 learnings (scope: global)` (on stderr, and only when there are any). The throwaway robots of the other special modes (`/verify`, `/decompose`, `/orchestrate` and the like) and the summarizer `/compact` uses don't get them. A `/spawn` specialist gets the learnings its chief holds, saved or taught this session; after a `/learn` or `/forget` that changes them, the next `/spawn` makes the specialist again. A one-shot run (`aia my_prompt`) with saving turned on uses the saved learnings but never adds to them.

The `scope` decides which file is used:

| Scope | File | Used by |
|-------|------|---------|
| `global` (default) | `global.md` | every session |
| `project` | `project-NAME-HASH.md` | sessions started inside the same project: the nearest directory holding `.git` (each git worktree and submodule counts as its own project), or the current directory outside a repository |
| `role` | `role-ID.md` (`role-ID-HASH.md` for a role id with uppercase or unusual characters) | sessions with the same `--role`; without a role, AIA notes that it is using `global.md` |

The files live in `~/.config/aia/learnings/` (change it with `learnings.dir`; a relative path is taken from the current directory). Each is plain Markdown, one `- ` bullet per learning, with a continuation line indented by two spaces, so you can read and edit it by hand:

```markdown title="~/.config/aia/learnings/global.md"
# aia learnings (global)

- Answer in metric units.
- The staging database is read-only;
  ask before suggesting migrations.
```

When the list is full, the oldest learning is dropped and `/learn` tells you which. `/forget` cannot take a learning out of a robot that is already running (robot_lab has no way to do that), so it rebuilds the crew without it, as `/model` does, carrying every robot's conversation (without the old learnings in front of each message) and the recruits over, without asking any model; token counts and budgets start again. `learnings.*` settings changed with `/config` apply from the next session.

## Talking to more than one model

Start a chat with several models and each one answers every message:

```bash
aia --chat --model gpt-4o,claude-sonnet-4-5
```

Each model runs as a named robot. Begin a message with `@name` to talk to just one of them, or `@crew` to address all of them explicitly:

```text
@tobor what do you think of the other answer?
```

Use `/robots` to see the names. Building and managing a crew of robots, including adding and removing members during a chat, is covered in [Crews](../extending/crews.md). Merging the answers into one with `--consensus` is covered in [Multiple Models and Consensus](../extending/multi-model.md).

## Special modes for the next message

A few directives change how AIA handles **only your next message**: `/verify` gets two independent answers and reconciles them, `/decompose` splits a task into parallel sub-tasks, `/debate` has the robots argue it out, and there are others (`/concurrent`, `/delegate`, `/spawn`, `/orchestrate`). Only one can be active at a time. They're explained in [Advanced Modes](../extending/advanced-modes.md).

## Other useful options for chat

| Option | Effect in chat |
|--------|----------------|
| `--tokens` / `--cost` | Show token use, time (and cost) after every answer |
| `--speak` | Read every answer aloud ([Images and Speech](../extending/images-and-speech.md)) |
| `--thinking` | Show `<think>…</think>` reasoning that some local models emit (hidden by default) |
| `--output FILE` | Record the conversation (your messages as `You:`, answers as `AI:`) |
| `--tools`, `--mcp` | Give the model [tools](../extending/tools.md) and [MCP servers](../extending/mcp.md) |

If you use [plugins](../prompts/plugins.md), AIA watches your plugins directory during a chat and loads, reloads or unloads plugin files as you add, edit or delete them, with no restart needed.

## See also

- [Reference: Directives](../reference/directives.md)
- [Context Files and Piping](context-and-piping.md)
- [Crews](../extending/crews.md)
- [Output, History and Usage](output-and-history.md)
