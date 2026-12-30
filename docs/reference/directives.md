# Directives Reference

This page lists every AIA directive in alphabetical order, with its aliases, arguments and an example. For an introduction, read [Directives](../prompts/directives.md) first.

## Syntax

| Where | Form | Notes |
|-------|------|-------|
| Chat | `/name arg1 arg2` | Must be on a line by itself. The name is case-insensitive. Arguments are split on spaces, and quotes don't group words. |
| Prompt file | `<%= name 'arg1', 'arg2' %>` | An ERB tag. Its result replaces the tag. A directive with no arguments is just `<%= name %>`. |

**Use in** shows where each directive is meant to be used:

- **Chat**: designed for interactive sessions.
- **Prompt**: returns text, so it is useful inside a prompt file.
- **Both**: useful in either place.

**Chat output** describes what happens to the result in a chat session:

- **Sent**: AIA prints the result and also sends it to the model as part of the conversation.
- **Shown**: AIA prints the result only. Nothing reaches the model.
- **Next prompt**: AIA turns on a mode that applies to your next message only.

## Summary

| Directive | Aliases | Use in | Chat output | Purpose |
|-----------|---------|--------|-------------|---------|
| [`/add_recruit`](#add_recruit) | `/add` | Chat | Shown | Add a persistent robot to the crew |
| [`/available_models`](#available_models) | `/am`, `/available`, `/models`, `/all_models`, `/llms` | Chat | Shown | Search the model list |
| [`/checkpoint`](#checkpoint) | `/ckp`, `/cp` | Chat | Shown | Save a point in the conversation |
| [`/checkpoints_list`](#checkpoints_list) | `/checkpoints` | Chat | Shown | List checkpoints |
| [`/clear`](#clear) | | Chat | Shown | Forget the conversation |
| [`/compact`](#compact) | | Chat | Shown | Shrink the conversation to free context |
| [`/compare`](#compare) | `/cmp` | Chat | Shown | Ask several models the same thing |
| [`/concurrent`](#concurrent) | `/conc` | Chat | Next prompt | Query MCP server groups in parallel |
| [`/config`](#config) | `/cfg` | Chat | Shown | Show or change settings |
| [`/cost`](#cost) | | Chat | Shown | Token and cost report as CSV |
| [`/debate`](#debate) | | Chat | Next prompt | Multi-round debate between robots |
| [`/decompose`](#decompose) | | Chat | Next prompt | Split a prompt into parallel sub-tasks |
| [`/delegate`](#delegate) | `/del` | Chat | Next prompt | Assign sub-tasks to robots via TrakFlow |
| [`/drop_recruit`](#drop_recruit) | `/drop` | Chat | Shown | Remove a robot from the crew |
| [`/forget`](#forget) | | Chat | Shown | Remove a learning |
| [`/help`](#help) | | Chat | Shown | List all directives |
| [`/include`](#include) | | Both | Sent | Insert another file, processed as a prompt |
| [`/index`](#index) | | Chat | Shown | Add files to the session's document index |
| [`/insert`](#insert) | `/read` | Both | Sent | Insert a file's raw text |
| [`/learn`](#learn) | | Chat | Shown | Teach a robot something to keep in mind |
| [`/learnings`](#learnings) | | Chat | Shown | List the learnings |
| [`/mcp`](#mcp) | | Chat | Shown | MCP server status and tools |
| [`/model`](#model) | | Chat | Shown | Show or switch the model |
| [`/new`](#new) | | Chat | Shown | Start a fresh conversation as a new saved session |
| [`/orchestrate`](#orchestrate) | `/orch` | Chat | Next prompt | Three-tier orchestration |
| [`/paste`](#paste) | `/clipboard` | Both | Sent | Insert the clipboard contents |
| [`/plan`](#plan) | | Chat | Sent | Create a TrakFlow plan |
| [`/plugins`](#plugins) | | Chat | Shown | List loaded plugins |
| [`/recall`](#recall) | | Chat | Shown (`--send`: Sent) | Find passages in the indexed files |
| [`/reskill`](#reskill) | | Chat | Shown | Reset a crew member with new skills |
| [`/restore`](#restore) | | Chat | Shown | Go back to a checkpoint |
| [`/review`](#review) | `/context` | Chat | Shown | Show the conversation |
| [`/robot`](#robot) | | Chat | Shown | ASCII robot art |
| [`/robots`](#robots) | | Chat | Shown | Show the active robot(s) |
| [`/ruby`](#ruby) | `/rb` | Chat | Sent | Run Ruby (needs `--allow-ruby-eval`) |
| [`/say`](#say) | | Chat | Shown | Speak text aloud |
| [`/search`](#search) | `/find` | Chat | Shown | Find earlier messages in the conversation |
| [`/session`](#session) | | Chat | Shown | Show the saved session, or save this conversation as a new one |
| [`/skill`](#skill) | | Both | Sent | Insert a skill's text |
| [`/skills`](#skills) | | Chat | Shown | List skills |
| [`/spawn`](#spawn) | | Chat | Next prompt | One-off specialist robot |
| [`/task`](#task) | | Chat | Sent | Create a TrakFlow task |
| [`/tasks`](#tasks) | `/tf` | Chat | Sent | Show TrakFlow ready tasks |
| [`/temperature`](#temperature) | `/temp` | Chat | Shown | Set temperature |
| [`/tools`](#tools) | | Chat | Shown | List available tools |
| [`/top_p`](#top_p) | `/topp` | Chat | Shown | Set top-p |
| [`/verify`](#verify) | | Chat | Next prompt | Two answers plus reconciliation |
| [`/webpage`](#webpage) | `/website`, `/web` | Both | Sent | Insert a web page as Markdown |

Front matter keys such as `next:` and `pipeline:` aren't directives. See [Prompt Files](../prompts/prompt-files.md#front-matter-keys). There are no `/next` or `/pipeline` chat directives.

---

## /add_recruit

**Aliases:** `/add` · **Use in:** Chat · **Chat output:** Shown

```text
/add_recruit NAME [PROVIDER/MODEL] [skill:ID[,ID...]] [SYSTEM PROMPT...]
```

Adds a robot named `NAME` to the crew. A recruit stays for the rest of the session, and you can address it with `@NAME`.

- With only a name, the recruit uses the session's model.
- Use `-` or `inherit` in place of a model to keep the session's model while still giving a system prompt.
- Each `skill:ID` token assigns one or more [skills](../everyday/roles-and-skills.md). The skills become the recruit's role.
- Everything after the model is the recruit's system prompt.

```text
/add_recruit critic openai/gpt-4o You are a blunt code reviewer.
/add tester - skill:rspec_writer
```

AIA replies `Recruited 'critic' into the crew (openai/gpt-4o).` If it can't add the recruit, it replies `Recruit failed: ...`. See [Crews](../extending/crews.md).

## /available_models

**Aliases:** `/am`, `/available`, `/models`, `/all_models`, `/llms` · **Use in:** Chat · **Chat output:** Shown

```text
/available_models [TERM ...]
```

Lists models with their provider, input price per million tokens, context window, modalities and capabilities.

- A plain term (or `+term`) keeps the models whose entry contains it.
- `-term`, `~term` or `!term` removes the models whose entry contains it.
- A term with `_to_`, such as `text_to_image`, filters by modality.
- If your current model has a `provider/` prefix, AIA asks that provider for its live model list instead.

```text
/models claude -haiku
/am text_to_image
```

## /checkpoint

**Aliases:** `/ckp`, `/cp` · **Use in:** Chat · **Chat output:** Shown

```text
/checkpoint [NAME]
```

Saves the current conversation under `NAME`. Without a name, checkpoints are numbered `1`, `2`, `3` and so on. The name `pre-compact` is reserved for the checkpoint [`/compact`](#compact) saves. Checkpoints last only for the current chat, unless the chat is saved as a [session](#session): then they are saved with it, `pre-compact` included, and come back in the same order when you resume it.

```text
/checkpoint before_refactor
Checkpoint 'before_refactor' created at position 6.
```

## /checkpoints_list

**Aliases:** `/checkpoints` · **Use in:** Chat · **Chat output:** Shown

Lists the saved checkpoints with their position, the time each was created, and a preview of the last message you sent before it.

```text
/checkpoints

=== Available Checkpoints ===
  before_refactor: position 6, created 14:02:11
    → "Now refactor the parser to use a state machine"
=== End of Checkpoints ===
```

## /clear

**Use in:** Chat · **Chat output:** Shown

```text
/clear [--all]
```

Removes the conversation history from every robot in the session. The system prompt is kept unless you add `--all`. All checkpoints are deleted too.

```text
/clear
Chat context cleared.
```

In a resumed session, saved robots that could not be restored (see [`/session`](#session)) are dropped too, and named:

```text
Chat context cleared. Also dropped saved robots that were not restored: Ada.
```

## /compact

**Use in:** Chat · **Chat output:** Shown

```text
/compact [--summary] [FOCUS...]
```

Shrinks the conversation of every robot in the session to free room in the context window.

By default AIA compacts by relevance, using robot_lab's history compression. Each earlier message is compared with the last three exchanges: messages on the same subject are kept, messages on another subject are dropped, and those in between are condensed to a sentence or two by the session's first model. The last three exchanges, the system prompt and all tool calls and results are always kept, along with the message that asked for each kept tool call. A condensing request that comes back empty drops that message. Any `FOCUS` words are passed to the condensing requests as things to keep.

With `--summary`, each robot's whole conversation is replaced by one summary message, written by the session's first model for the model to continue from: goals, decisions, constraints, your preferences, file paths and identifiers, open questions and next steps. The summary is followed by a short acknowledgement from the assistant, so the conversation still ends on an answer. The system prompt is kept. `FOCUS` words get extra attention in the summary.

The summaries come from a separate short-lived robot with no tools and no MCP servers, so the requests don't appear in your conversation. It has the same [`robot`](config-keys.md#robot) budgets as any other robot, and what it spends is included in [`/cost`](#cost), as rows for the first model labelled `compaction`; the requests are not counted as chat turns. If it can't be set up, the default mode drops the in-between messages instead and says so, and `--summary` stops with an error.

Before changing anything, AIA saves the conversation as the checkpoint `pre-compact` (replacing an earlier one), so `/restore pre-compact` undoes the compaction. When there is nothing to compact, AIA says so and saves no checkpoint. If a summary request fails, nothing is changed and AIA prints one line saying why. When the request that crosses the summarizer's token or cost budget completes, its reply is still used, and the report says the budget is now spent:

```text
The summarizer's budget is now spent (Token budget reached: 51,200 tokens used of 50,000); its last reply was still used.
```

When a later request is refused because the budget is already spent, the default mode keeps what was already condensed, drops the remaining in-between messages (as it does with no summarizer), applies the result and says so:

```text
The summarizer hit its limit part way (Token budget reached: 51,200 tokens used of 50,000), so the remaining less relevant turns were dropped instead of condensed. Raise robot.token_budget with /config.
```

With `--summary`, a refused request changes nothing, and the line names the limit and the setting to raise:

```text
Compaction stopped, conversation unchanged: the summarizer hit its limit (Token budget reached: 51,200 tokens used of 50,000). Raise robot.token_budget with /config.
```

The relevance mode needs the `classifier` gem, which AIA installs.

```text
/compact
Compacted the conversation by relevance.
  Tobor: 24 → 15 messages, ~9,120 → ~4,310 tokens
/restore pre-compact undoes this.

/compact --summary database schema
Replaced the conversation with a summary.
  Tobor: 15 → 3 messages, ~4,310 → ~620 tokens
/restore pre-compact undoes this.
```

## /compare

**Aliases:** `/cmp` · **Use in:** Chat · **Chat output:** Shown

```text
/compare PROMPT --models MODEL1,MODEL2[,...]
```

Sends the prompt to each listed model separately and prints each response under the model's name. The models don't see your conversation.

Every word that isn't part of `--models` belongs to the prompt.

```text
/compare Write a haiku about autumn --models gpt-4o-mini,claude-haiku-4-5
```

## /concurrent

**Aliases:** `/conc` · **Use in:** Chat · **Chat output:** Next prompt

Runs your next message with your MCP servers split into independent groups that are queried in parallel. This needs more than one MCP server that is relevant to the prompt, in at least two groups. Otherwise the message runs normally. To do this automatically on every prompt, use `--concurrent-auto`. See [MCP Servers](../extending/mcp.md).

```text
/concurrent
Compare the open GitHub issues with the TODOs in the local repository.
```

## /config

**Aliases:** `/cfg` · **Use in:** Chat · **Chat output:** Shown

```text
/config                  # show every setting
/config SECTION          # show one top-level section, e.g. llm, flags, output
/config KEY VALUE        # change a setting
```

`KEY` can be:

- An option name, such as `temperature`, `max_tokens`, `debug`, `verbose`, `consensus` or `tokens`
- A dotted path, such as `llm.max_tokens` or `output.file`

The change lasts for the rest of the session only. Model settings such as `temperature`, `top_p` and `llm.*` apply from your next message: AIA retunes the running robot, and every crewmate, without losing the conversation. See [Configuration Precedence](../configuration/precedence.md#when-layers-6-and-7-take-effect). If you try to set an unknown key such as `x`, AIA prints `Warning: Unknown config option 'x'`.

```text
/config llm
/config debug true
/config llm.max_tokens 4000
```

!!! note "Value types"
    - `temperature` takes a number and `llm.max_tokens` takes an integer. If AIA cannot convert the value, it warns you and keeps the previous setting.
    - For `debug` and `verbose`, `true`, `t`, `yes`, `y`, `on`, `1`, `yea`, `yeah`, `yep` and `yup` turn the flag on, regardless of case. **Anything else turns it off**, including a typo.
    - For `tokens`, `true`, `yes`, `on` and `1` turn it on. `false`, `no`, `off` and `0` turn it off. These words are case-insensitive. Other values remain strings, so even a typo like `flase` enables token reporting.
    - For list settings, separate items with commas.

## /cost

**Use in:** Chat · **Chat output:** Shown

Prints a CSV table of the session's turns. It shows the model, input, output and total tokens, the cost and the elapsed time for each turn, followed by a `TOTAL` row. If an output file is set, the CSV is also appended to it.

Every robot that ran is included, not only the one that answered you: a crewmate the chief asked through a tool, `/spawn` specialists, the robots of `/debate`, `/delegate`, `/decompose` and `/orchestrate`, their planning probes, the `/compact` summarizer and a `/model` history replay. A multi-model turn has a row per model. Runs that report no tokens are left out. A tool loop is counted by its last request (robot_lab reports the tokens of the final response), and `/compare` is not counted.

When some row was not the conversation itself, a last `purpose` column says what it was for: `compaction` (the `/compact` summarizer), `model_summary` or `model_replay` (`/model` carrying the conversation over), `probe` (the planning probes of `/spawn` and `/decompose`), or the special mode that ran (`debate`, `delegate`, `decompose`, `orchestrate`, `spawn`, `verify`, `concurrent_mcp`). Rows of the conversation, including the answer a special mode gives you, leave it empty.

`/cost` covers this run of AIA. A [resumed session](../everyday/chat.md#saving-and-resuming-conversations) starts from zero: the session file keeps the conversation, not what it cost.

```text
/cost

model,input_tokens,output_tokens,total_tokens,cost,elapsed
gpt-4o-mini,412,256,668,$0.00022,2.1s
TOTAL,412,256,668,$0.00022,2.1s
```

After a `/compact --summary`:

```text
model,input_tokens,output_tokens,total_tokens,cost,elapsed,purpose
gpt-4o-mini,412,256,668,$0.00022,2.1s,
gpt-4o-mini,1210,340,1550,$0.00039,3.4s,compaction
TOTAL,1622,596,2218,$0.00061,3.4s,
```

## /debate

**Use in:** Chat · **Chat output:** Next prompt

Your next message becomes the subject of a debate among the robots in the session. The debate runs at least 2 rounds and at most 5, and stops early when the robots agree. You need at least two robots, from several models (`--model a,b`) or from recruits. With only one robot, the message runs normally. See [Advanced Modes](../extending/advanced-modes.md).

```text
/debate
Should a small team start with a monolith or microservices?
```

## /decompose

**Use in:** Chat · **Chat output:** Next prompt

Splits your next message into independent sub-tasks, runs them in parallel, and combines the results. Timing figures show how long the work took in parallel compared with one after another. If the message can't usefully be split, it runs normally.

```text
/decompose
Summarize the pros and cons of Postgres, MySQL and SQLite for a mobile backend.
```

## /delegate

**Aliases:** `/del` · **Use in:** Chat · **Chat output:** Next prompt

Breaks your next message into sub-tasks, assigns each one to a robot in the crew, records the plan in TrakFlow, and runs it. This needs more than one robot and TrakFlow, which AIA starts on first use, creating the TrakFlow project if there is none. Otherwise the message runs normally.

```text
/delegate
Design the database schema, write the migration, and write tests for it.
```

## /drop_recruit

**Aliases:** `/drop` · **Use in:** Chat · **Chat output:** Shown

```text
/drop_recruit NAME
```

Removes a recruit from the crew.

```text
/drop critic
Dropped 'critic' from the crew.
```

## /forget

**Use in:** Chat · **Chat output:** Shown

```text
/forget N
/forget all
```

Removes learning `N` (as numbered by [`/learnings`](#learnings)) from every robot that holds it and, when learnings are saved, from the learnings file. `/forget all` removes every learning.

robot_lab cannot take a learning out of a running robot, so when a robot holds it AIA rebuilds the crew without it, as [`/model`](#model) does. The new crew takes over only once it is complete, and the learning leaves the saved file only after that: if the rebuild fails, AIA says so and nothing changes. A recruit that cannot be recruited again is named, one line each. Each robot's conversation and the recruits are carried over, with the old learnings taken off the front of each message, and no model is asked anything; token counts and budgets start again.

```text
/forget 2
Forgot "Answer in metric units." (held by Tobor); rebuilt the crew without it, conversation kept.
```

## /help

**Use in:** Chat · **Chat output:** Shown

Lists every directive, including [custom ones](../prompts/directives.md#writing-your-own-directive), grouped by category with their aliases and descriptions.

## /include

**Use in:** Both · **Chat output:** Sent

```text
/include PATH                       # chat
<%= include 'PATH' %>               # prompt file
```

Inserts another file after processing it as a prompt. Its shell references, ERB and parameters are all handled, and it can include other files in turn. In a prompt file, `PATH` is relative to the directory of the file that contains the tag. In chat, it is relative to your current directory. Include loops are detected and stop with an error. `include` isn't available in executable or piped prompts. Use `insert` there.

```markdown
<%= include 'shared/house_style.md' %>
```

## /index

**Use in:** Chat · **Chat output:** Shown · **Needs:** the `robot_lab-document_store` gem

```text
/index [PATH...]
```

Reads files into the session's document index, for [`/recall`](#recall). `PATH` can be a file or a glob (`docs/**/*.md`), relative to the current directory. Each file is cut into passages of at most 1,500 characters at blank lines; indexing a file again replaces its passages. Directories, missing files, files over 1 MB, empty or binary files and text that is not UTF-8 are skipped and named, and one `/index` takes at most 200 files. Without a path it lists the indexed files. The index is kept in memory: it survives `/model` and `/clear`, but not the end of AIA, and is not saved with `--session`; resuming a saved session names the files it had indexed, so you can index them again. See [Optional extension gems](../extending/extension-gems.md#document-index-robot_lab-document_store).

```text
/index docs/**/*.md
Indexed 12 files; the index holds 87 passages.
  docs/configuration/security.md (6 passages)
  ...
```

## /insert

**Aliases:** `/read` · **Use in:** Both · **Chat output:** Sent

```text
/insert PATH
<%= insert 'PATH' %>
```

Inserts a file's text exactly as it is, with no shell expansion, ERB or parameters. Paths resolve the same way as for `include`, or against the current directory when there is no prompt file.

```markdown
Review this code:

<%= insert 'lib/parser.rb' %>
```

## /learn

**Use in:** Chat · **Chat output:** Shown

```text
/learn TEXT
/learn @NAME TEXT
/learn @crew TEXT
```

Teaches the chief a learning: a note robot_lab adds to the front of every message the robot is sent. `@NAME` teaches that crew member instead, and `@crew` teaches every member. A leading `@word` that names no robot is part of the text, as with [`/search`](#search): `/learn @param tags are required` teaches the chief that sentence. A learning that one the robot already holds covers (the same text, or text contained in it) is reported as a duplicate; a longer learning that contains an existing one replaces it.

With [`learnings.enabled`](config-keys.md#learnings) the learning is also saved, and the reply ends with `-- saved.`, naming any saved learning it replaced; when the list is full the oldest saved learning is dropped and named. It ends with `-- already saved.` when the saved file already holds it (or a learning that covers it), and with `-- not saved: REASON` when it could not be written. Without it, the first `/learn` of the session says the learnings will not be saved. See [Learnings](../everyday/chat.md#learnings-things-the-robots-should-keep-in-mind).

```text
/learn @crew Answer in metric units.
Learned by Tobor and critic: "Answer in metric units." -- saved.
```

## /learnings

**Use in:** Chat · **Chat output:** Shown

Lists the learnings, numbered for [`/forget`](#forget). When more than one robot holds learnings, they are listed per robot, and a learning keeps the same number under each robot. Each is marked `[saved]` or `[this session only]`, and the last line says where they are saved. In a chat saved as a [session](#session), the `[this session only]` learnings are saved with the session and come back when you resume it.

```text
/learnings
Learnings (Tobor):
  1. Answer in metric units.  [saved]
  2. The demo is on Friday.  [this session only]
Saved in /home/me/.config/aia/learnings/global.md (global scope).
```

## /mcp

**Use in:** Chat · **Chat output:** Shown

Shows how many MCP servers are defined, connected and failed. It lists each connected server's tools and the error for each failed server.

```text
/mcp

MCP Server Status
=================
Defined: 2  Connected: 1  Failed: 1

Connected Servers:
  github (26 tools)
    - list_issues
    ...
Failed Servers:
  postgres: connection refused
```

## /model

**Use in:** Chat · **Chat output:** Shown

```text
/model                       # show details of the current model(s)
/model MODEL[,MODEL...]      # switch to one or more models
```

With no argument, AIA shows the current model's details. With several models, it shows each one's provider, context window, prices and capabilities.

Switching keeps your conversation: by default the old model summarizes it for the new one. Set `model_switch_history` to `replay` (re-send your messages) or `clean` (start fresh). `MODEL` can also be an alias such as `sonnet` or `cheap`, or one you define under `model_aliases`.

See [Choosing Models](../everyday/models.md).

```text
/model claude-sonnet-4
/model gpt-4o,claude-sonnet-4
```

## /new

**Use in:** Chat · **Chat output:** Shown

```text
/new [NAME]
```

Starts a fresh conversation and saves it as session `NAME` from now on. Every robot's conversation and all checkpoints are cleared, as `/clear` does; the system prompt is kept. The previous session's file is kept, so `aia --chat --session OLD` still continues it; saved robots it could not restore stay in that file, and `/new` names them. Without a name, the session is named after the current time, such as `20261201-140311`. If no session was active, `/new` starts saving from now. AIA will not reuse the name of a session that already exists. To keep the conversation instead of clearing it, use [`/session save NAME`](#session).

```text
/new parser-rewrite
Started new session 'parser-rewrite' (/Users/you/.config/aia/sessions/parser-rewrite.json). Session 'refactor' is kept.
```

See [Saving and resuming conversations](../everyday/chat.md#saving-and-resuming-conversations).

## /orchestrate

**Aliases:** `/orch` · **Use in:** Chat · **Chat output:** Next prompt

Treats your next message as a set of application requirements. Three tiers of robots work on it: an orchestrator, lead agents and specialists. See [Advanced Modes](../extending/advanced-modes.md).

```text
/orchestrate
Build a command-line tool that tracks reading habits, with a SQLite store and a weekly report.
```

## /paste

**Aliases:** `/clipboard` · **Use in:** Both · **Chat output:** Sent

Inserts the text on your system clipboard.

```text
/paste
```

```markdown
Fix the grammar in this paragraph:

<%= paste %>
```

## /plan

**Use in:** Chat · **Chat output:** Sent

```text
/plan DESCRIPTION
```

Creates a TrakFlow item from the description. AIA starts TrakFlow on first use, creating the TrakFlow project if there is none. If TrakFlow cannot start, AIA prints `TrakFlow not available. Run 'tf init' to initialize a project.`

```text
/plan Migrate the reporting jobs from cron to Solid Queue
```

## /plugins

**Use in:** Chat · **Chat output:** Shown

Lists the [plugins](../prompts/plugins.md) that are currently loaded, by file name without `.rb`.

## /recall

**Use in:** Chat · **Chat output:** Shown; with `--send`, Sent · **Needs:** the `robot_lab-document_store` gem

```text
/recall QUERY...
/recall --send QUERY...
```

Finds the five passages in the [`/index`](#index)ed files most like `QUERY` and prints them, best first, with their file, passage number, score and the start of the text. Nothing is sent to the model. With `--send` the passages are sent, in full, as your message, so the model answers with them in front of it; you see exactly what is sent. Matching goes by meaning when the gem can use fastembed, and by shared words otherwise.

```text
/recall how are API keys protected
Passages for "how are API keys protected" (shown, not sent; /recall --send QUERY sends them):
1. docs/configuration/security.md #1  score 0.71
   Protect your API keys ...
```

## /reskill

**Use in:** Chat · **Chat output:** Shown

```text
/reskill NAME [skill:ID[,ID...]] [SYSTEM PROMPT...]
```

Clears a crew member's conversation and gives it new skills, a new system prompt, or both.

```text
/reskill critic skill:security_review
Reskilled 'critic' with security_review (clean slate).
```

## /restore

**Use in:** Chat · **Chat output:** Shown

```text
/restore [NAME]
```

Returns the conversation to a checkpoint. Everything after it is discarded, and so are any checkpoints saved after it. Without a name, AIA restores the checkpoint before the most recent one. That takes at least two checkpoints, not counting the `pre-compact` checkpoint that [`/compact`](#compact) saves: `/compact` does not change where a bare `/restore` goes. Use `/restore pre-compact` to undo a compaction.

```text
/restore before_refactor
Context restored to checkpoint 'before_refactor' (position 6).
```

## /review

**Aliases:** `/context` · **Use in:** Chat · **Chat output:** Shown

Prints the conversation so far, one numbered line per message, with 📍 markers where checkpoints were saved. A checkpoint saved before the conversation was changed (by `/compact`, `/restore`, or `/model` handing the history over) no longer marks a point in it; instead of a marker, the header names it on a line starting `Not in this conversation`. Long messages are shortened, and tool calls are summarized.

The header includes the context use: the estimated tokens in the conversation (message characters / 4, the estimate robot_lab uses) and the share of the model's context window they fill. The window is `robot.context_window` when set, otherwise the model registry's value. For a model the registry doesn't know, only the tokens are shown.

```text
Total messages: 24
Context use: ~9,120 tokens (7% of a 128,000-token window)
```

## /robot

**Use in:** Chat · **Chat output:** Shown

Prints AIA's ASCII robot.

## /robots

**Use in:** Chat · **Chat output:** Shown

Shows the active robot or robots and the mode: Single, Crew, Parallel, Pipeline or Consensus. For each robot it shows the model and provider, the cost per 1K input and output tokens, how many local and MCP tools it has, and its role.

## /ruby

**Aliases:** `/rb` · **Use in:** Chat · **Chat output:** Sent

```text
/ruby RUBY CODE
```

Evaluates one line of Ruby and sends the result to the model. **Disabled by default.** Enable it with `--allow-ruby-eval`, or with `flags: { allow_ruby_eval: true }` in `~/.config/aia/aia.yml`. While it is disabled, the directive only prints an error. While it is enabled, AIA prints a warning to STDERR before it runs the code. If the code raises an error, the error message is sent in place of a result.

```text
/ruby Dir.glob('spec/**/*_spec.rb').size
```

See [ERB & Shell](../prompts/erb-and-shell.md#running-ruby-in-chat-ruby) and [Security](../configuration/security.md).

## /say

**Use in:** Chat · **Chat output:** Shown

```text
/say TEXT
```

Speaks the text with your speak command (`--speak-command` or `audio.speak_command`; the macOS `say` command by default). With `say`, AIA uses your voice (`--voice` or `audio.voice`) if you've set one. Without text, AIA prints `Usage: /say TEXT` and sends nothing to the model. To have every response spoken, use `--speak`. See [Images & Speech](../extending/images-and-speech.md).

```text
/say The build is green
```

## /search

**Aliases:** `/find` · **Use in:** Chat · **Chat output:** Shown

```text
/search [@NAME] QUERY...
```

Finds the messages in the conversation that best match `QUERY` and prints up to five, best first, with their position (the number `/review` shows), who wrote them, the match score and the start of the text. Only your messages and the model's replies are searched; the system prompt and tool results are not. The search is on the chief's conversation, or a crew member's when the query starts with `@NAME`. A leading `@word` that names no robot is searched as part of the query. It matches word stems (via the `classifier` gem), so `migrate` finds `migrations`, but it does not match meaning.

```text
/search database migration
Messages in Tobor's conversation matching "database migration" (best first):
  #6 [User] 0.48  How should I order the database migrations for the users table?
  #7 [Assistant] 0.41  Run the migration that creates users first, then the one that adds...
```

## /session

**Use in:** Chat · **Chat output:** Shown

```text
/session
/session save NAME
```

Shows the session the chat is being saved to: its name and file, the number of messages each robot holds (not counting the system prompt), saved robots a resume could not restore, the number of checkpoints, and when it was last saved. While saves are failing it adds a `NOT SAVED` line with the reason. Without an active session, it says so and how to start one.

`/session save NAME` saves the current conversation, its checkpoints and session-only learnings as a new session `NAME` and saves there from then on; nothing is cleared. The previous session's file stays as it was last saved. Use it when the session file was changed by another `aia` (every save fails then), or to branch a conversation. Without a name, the session is named after the current time. AIA will not reuse the name of a session that already exists. Without an active session, it starts one.

```text
/session save refactor-b
Saved this conversation as session 'refactor-b' (/Users/you/.config/aia/sessions/refactor-b.json); it is saved there from now on.
```

```text
/session

Session: refactor
File: /Users/you/.config/aia/sessions/refactor.json
Messages:
  Tobor: 12
Checkpoints: 1
Last saved: 2026-12-01 14:03:11
```

## /skill

**Use in:** Both · **Chat output:** Sent

```text
/skill ID
<%= skill 'ID' %>
```

Inserts the `SKILL.md` text of a skill from your skills directory (default `~/.prompts/skills`). `ID` can be the start of a skill's directory name, or a path that begins with `/`, `./`, `../` or `~/`, to a skill folder or to a `.md` / `.markdown` file. See [Roles & Skills](../everyday/roles-and-skills.md).

```text
/skill changelog
```

## /skills

**Use in:** Chat · **Chat output:** Shown

```text
/skills [TERM ...]
```

Lists the skills in your skills directory with their name and description. Terms filter the list by the text of each skill's front matter: a plain term must appear, and a `-term` must not.

```text
/skills ruby -rails
```

## /spawn

**Use in:** Chat · **Chat output:** Next prompt

```text
/spawn                                       # AIA picks a specialist for the next prompt
/spawn TYPE                                  # a specialist of this kind
/spawn NAME PROVIDER/MODEL [SYSTEM PROMPT]   # exactly the specialist you describe
```

Creates a one-off specialist robot to answer your next message. Unlike a [recruit](#add_recruit), a spawned specialist doesn't join the crew. In the full form, use `-` or `inherit` as the model to keep the session's model, and add `skill:<id>` to give the specialist a skill. A specialist gets the chief's tools and MCP servers. See [Crews](../extending/crews.md).

```text
/spawn security
Review this login controller for vulnerabilities: <%= insert 'app/controllers/sessions_controller.rb' %>
```

## /task

**Use in:** Chat · **Chat output:** Sent

```text
/task TITLE
```

Creates a TrakFlow task with the given title. Like `/plan`, it needs an initialized TrakFlow project.

```text
/task Add retry logic to the webhook sender
```

## /tasks

**Aliases:** `/tf` · **Use in:** Chat · **Chat output:** Sent

```text
/tasks             # ready tasks
/tasks summary     # project summary
```

Shows TrakFlow tasks that are ready to work on, or a summary of the project.

## /temperature

**Aliases:** `/temp` · **Use in:** Chat · **Chat output:** Shown

```text
/temperature VALUE
```

Sets the sampling temperature for the rest of the session. Lower values give more focused answers, and higher values give more varied ones. This is the same as `/config temperature VALUE`. The running robot and each crewmate use the new value on the next message. You can keep the current conversation.

```text
/temp 0.2
```

## /tools

**Use in:** Chat · **Chat output:** Shown

```text
/tools [FILTER]
```

Lists the tools the model can call, both local and MCP, with their descriptions. `FILTER` keeps only the tools whose name or description contains that text. See [Tools](../extending/tools.md).

```text
/tools file
```

## /top_p

**Aliases:** `/topp` · **Use in:** Chat · **Chat output:** Shown

```text
/top_p VALUE
```

Sets top-p (nucleus) sampling for the rest of the session. This is the same as `/config top_p VALUE`. The new value takes effect on the next message without a `/model` switch. Some providers reject requests that set both temperature and top-p.

## /verify

**Use in:** Chat · **Chat output:** Next prompt

```text
/verify [TEMPERATURE_DELTA]
```

Gets two independent answers to your next message, then reconciles them into one answer. This is useful for questions where a single answer might be confidently wrong.

```text
/verify
How many weekdays are there between 2026-11-02 and 2026-12-25 inclusive?
```

With several models configured, the verifiers use the first and second models and the reconciler uses the third (or the first, if there are only two). With one model, all three use it.

The optional `TEMPERATURE_DELTA` (a number of 0 or more) runs verifier A at the configured temperature minus the delta and verifier B at plus the delta, clamped to 0.0–1.0, so the two answers differ more. `/verify 0.3` with temperature 0.7 gives 0.4 and 1.0.

When the two answers already say the same thing, there is nothing to reconcile: aia skips the reconciler's request, shows the first answer, and says so in one line, such as `The two answers agree (similarity 0.98); reconciliation skipped.` Agreement is judged strictly, since a missed disagreement is what `/verify` is for: the answers must score at least 0.95 on robot_lab's `Convergence.similarity` (stemmed word frequencies) and use the same words and numbers, so a paraphrase, or an answer that differs in one name or figure, is still reconciled. Without the `classifier` gem the reconciler always runs.

## /webpage

**Aliases:** `/website`, `/web` · **Use in:** Both · **Chat output:** Sent

```text
/webpage URL
<%= webpage 'URL' %>
```

Fetches a web page through the [pure.md](https://pure.md) service and inserts it as Markdown. This requires the `PUREMD_API_KEY` environment variable. Without it, AIA prints `ERROR: PUREMD_API_KEY is required in order to include a webpage`.

```text
/web https://docs.ruby-lang.org/en/master/NEWS_md.html
```

## See also

- [Directives](../prompts/directives.md): concepts, categories and writing your own
- [Chat Sessions](../everyday/chat.md): directives in everyday chat
- [CLI Options](cli.md): the command-line equivalents of many settings
