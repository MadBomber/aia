# Configuration Keys

Every setting aia understands, section by section, with its type, default, environment variable and command-line option. The defaults shown are the ones built into aia 2.0.0.

Settings are written in YAML in `~/.config/aia/aia.yml` (see [The Config File](../configuration/config-file.md)). In this page a key is written as a dotted path: `llm.temperature` means

```yaml
llm:
  temperature: 0.7
```

The environment variable for a key is `AIA_` followed by the path in capitals, with `__` (two underscores) between levels: `llm.temperature` → `AIA_LLM__TEMPERATURE`. Read [Environment Variables](../configuration/environment.md) before using them for true/false settings.

To see the value of every key as aia will actually use it, run `aia --dump current.yml`.

!!! warning "Keys with no effect in 2.0.0"
    A few keys are still part of the configuration schema but nothing in aia 2.0.0 reads them. They are marked **No effect** below. Setting them does no harm, but don't expect a change.

---

## `llm` — generation parameters

| Key | Type | Default | Env | CLI | Meaning |
|---|---|---|---|---|---|
| `llm.temperature` | float | `0.7` | `AIA_LLM__TEMPERATURE` | `-t` | Randomness of the response. |
| `llm.max_tokens` | integer | `32767` | `AIA_LLM__MAX_TOKENS` | `--max-tokens` | Maximum length of the response. |
| `llm.top_p` | float | unset | `AIA_LLM__TOP_P` | `--top-p` | Nucleus sampling. Left unset because some models reject `temperature` and `top_p` together. |
| `llm.frequency_penalty` | float | `0.0` | `AIA_LLM__FREQUENCY_PENALTY` | `--frequency-penalty` | Penalizes repeated tokens. |
| `llm.presence_penalty` | float | `0.0` | `AIA_LLM__PRESENCE_PENALTY` | `--presence-penalty` | Encourages new topics. |

A prompt's front matter can set `temperature` and `top_p` for that prompt. See [Prompt Files](../prompts/prompt-files.md#front-matter-keys).

## `models` — which model(s) to use

A list. Each entry has a `name` and an optional `role`.

| Key | Type | Default | Env | CLI |
|---|---|---|---|---|
| `models` | list of `{name, role}` | `[{name: gpt-4o-mini}]` | `AIA_MODEL` | `-m`, `--model` |

```yaml
models:
  - name: claude-sonnet-4-6
  - name: ollama/llama3.2      # provider prefix
    role: reviewer             # a file in your roles directory
```

- A `name` can carry a provider prefix (`ollama/llama3.2`, `lms/qwen3`). The prefix is treated as a provider only if aia knows that provider; otherwise the whole string is the model name (as in `meta-llama/llama-4-maverick` on OpenRouter).
- More than one entry runs every prompt on every model. See [Multi-Model & Consensus](../extending/multi-model.md).
- `AIA_MODEL` takes the same comma-separated form as `-m`: `AIA_MODEL=gpt-4o,claude-sonnet-4-6`.

## `prompts` — where prompts, roles and skills come from

| Key | Type | Default | Env | CLI | Meaning |
|---|---|---|---|---|---|
| `prompts.dir` | path | `~/.prompts` | `AIA_PROMPTS__DIR` | `--prompts-dir` | Directory of prompt files. |
| `prompts.extname` | string | `.md` | `AIA_PROMPTS__EXTNAME` | — | File extension of prompt files. |
| `prompts.role` | string | unset | `AIA_PROMPTS__ROLE` | `-r`, `--role` | Role to apply. A role ID or a path to a file. |
| `prompts.roles_prefix` | string | `roles` | `AIA_PROMPTS__ROLES_PREFIX` | `--roles-prefix` | Subdirectory of `prompts.dir` holding role files. |
| `prompts.skills` | list | `[]` | — | `-s`, `--skill` | Skills to add to every prompt or chat session. |
| `prompts.system_prompt` | string | unset | `AIA_PROMPTS__SYSTEM_PROMPT` | `--system-prompt` | System prompt text, used in chat and one-shot runs. Literal text, not a prompt ID. |

## `skills`

| Key | Type | Default | Env | CLI | Meaning |
|---|---|---|---|---|---|
| `skills.dir` | path | `~/.prompts/skills` | `AIA_SKILLS__DIR` | `--skills-dir` | Directory whose subdirectories are skills. It does **not** follow `prompts.dir`; set it too if you move your prompts. |
| `skills.mode` | `inline` \| `auto` | `inline` | `AIA_SKILLS__MODE` | `--skills-mode MODE` | `inline` pastes the `--skill` skills into the system prompt. `auto` also lets robot_lab match the other skills in the skills directory to each message; it needs the `robot_lab-document_store` gem and works only with skills in `~/.prompts/skills`. `tools.allowed` and `tools.rejected` apply to skill scripts, but by whole skill: a skill with a script they remove is not offered. See [Optional extension gems](../extending/extension-gems.md#skills-matched-to-each-message-skillsmode-auto). Read at startup. |

## `output` — files aia writes

| Key | Type | Default | Env | CLI | Meaning |
|---|---|---|---|---|---|
| `output.file` | path or `false` | `temp.md` | `AIA_OUTPUT__FILE` | `-o`, `--no-output` | Where responses (and, in chat, your messages) are written as well as shown. `false` turns it off. |
| `output.append` | boolean | `false` | `AIA_OUTPUT__APPEND` | `-a`, `--append` | Add to `output.file` instead of emptying it at the start of a session. |
| `output.history_file` | path | `~/.prompts/_prompts.log` | `AIA_OUTPUT__HISTORY_FILE` | `--history-file`, `--no-history-file` | Chat input history (up-arrow recall). Rotated to `<file>.1` past 10 MB. |

## `audio` — speech

| Key | Type | Default | Env | CLI | Meaning |
|---|---|---|---|---|---|
| `audio.voice` | string | unset | `AIA_AUDIO__VOICE` | `--voice` | Voice name, passed to `say -v`. |
| `audio.speak_command` | string | `say` | `AIA_AUDIO__SPEAK_COMMAND` | `--speak-command` | Program that speaks responses. Other than `say`, it is called as `CMD TEXT OUTFILE` and the resulting file is played with `audio.player`. |
| `audio.player` | string | unset | `AIA_AUDIO__PLAYER` | — | Command that plays the file a custom speak command writes, e.g. `mpv --no-video`. Unset: the first of `afplay`, `mpv`, `ffplay`, `mpg123` found on your `PATH`. |
| `audio.speech_model` | string | unset | `AIA_AUDIO__SPEECH_MODEL` | `--speech-model` | Passed to the speak command as `$SPEECH_MODEL`. |
| `audio.transcription_model` | string | unset | `AIA_AUDIO__TRANSCRIPTION_MODEL` | `--transcription-model` | Speech-to-text model for the session. |

Turning speech on is a flag: `flags.speak`.

## `image` — image generation

| Key | Type | Default | Env | CLI |
|---|---|---|---|---|
| `image.model` | string | `gpt-image-1` | `AIA_IMAGE__MODEL` | `--image-model` |
| `image.size` | string | `1024x1024` | `AIA_IMAGE__SIZE` | `--image-size` |
| `image.quality` | string | `standard` | `AIA_IMAGE__QUALITY` | `--image-quality` |
| `image.style` | string | `vivid` | `AIA_IMAGE__STYLE` | `--image-style` |

Turning image generation on is a flag: `flags.paint` (`--paint`). See [Images & Speech](../extending/images-and-speech.md).

## `tools` — local tools

| Key | Type | Default | Env | CLI | Meaning |
|---|---|---|---|---|---|
| `tools.paths` | list of paths | `[]` | `AIA_TOOLS__PATHS` | `--tools` | Ruby files to load as tools. In the config file list files, not directories (`--tools` expands directories for you). |
| `tools.allowed` | list | unset (all) | `AIA_TOOLS__ALLOWED` | `--allowed-tools` | Keep only tools whose name contains one of these strings. |
| `tools.rejected` | list | unset | `AIA_TOOLS__REJECTED` | `--rejected-tools` | Drop tools whose name contains one of these strings. |
| `tools.approval` | `ask` \| `approve` \| `deny` | `ask` | `AIA_TOOLS__APPROVAL` | `--tool-approval` | How to handle tool calls that need approval and MCP input requests. See [Security](../configuration/security.md#tool-approval). |

!!! note
    In an environment variable, separate list items with commas: `AIA_TOOLS__ALLOWED=read,write`, `AIA_TOOLS__PATHS=~/tools/a.rb,~/tools/b.rb`.

## `flags` — on/off switches

| Key | Default | Env | CLI | Meaning |
|---|---|---|---|---|
| `flags.chat` | `false` | `AIA_FLAGS__CHAT` | `--chat` | Start a chat session. |
| `flags.cost` | `false` | `AIA_FLAGS__COST` | `--cost` | Show cost per turn. |
| `flags.debug` | `false` | `AIA_FLAGS__DEBUG` | `-d`, `--debug` | Debug output. |
| `flags.verbose` | `false` | `AIA_FLAGS__VERBOSE` | `-v` | Extra detail, and narration of each robot's LLM and tool calls on stderr. |
| `flags.fuzzy` | `false` | `AIA_FLAGS__FUZZY` | `-f` | Choose the prompt with fzf. |
| `flags.tokens` | `false` | `AIA_FLAGS__TOKENS` | `--tokens` | Show tokens and elapsed time per turn. |
| `flags.no_mcp` | `false` | `AIA_FLAGS__NO_MCP` | `--no-mcp` | Don't connect to MCP servers. |
| `flags.speak` | `false` | `AIA_FLAGS__SPEAK` | `--speak` | Speak responses. |
| `flags.shell` | `true` | `AIA_FLAGS__SHELL` | — | Expand `$(...)` and `$VAR` in prompts. A prompt's `shell:` front matter overrides it. |
| `flags.erb` | `true` | `AIA_FLAGS__ERB` | — | Render ERB (`<%= %>`) in prompts. A prompt's `erb:` front matter overrides it. |
| `flags.consensus` | `false` | `AIA_FLAGS__CONSENSUS` | `--consensus` | Merge multi-model answers into one. |
| `flags.track_pipeline` | `false` | `AIA_FLAGS__TRACK_PIPELINE` | `--track-pipeline` | Track pipelines in TrakFlow. |
| `flags.auto_tool_filter` | `true` | `AIA_FLAGS__AUTO_TOOL_FILTER` | `-A`, `--[no-]auto-tool-filter` | Offer only tools relevant to the prompt. |
| `flags.allow_ruby_eval` | `false` | `AIA_FLAGS__ALLOW_RUBY_EVAL` | `--allow-ruby-eval` | Enable the `/ruby` directive. |
| `flags.paint` | `false` | `AIA_FLAGS__PAINT` | `--paint` | Generate images instead of text. |
| `flags.thinking` | `false` | `AIA_FLAGS__THINKING` | `--[no-]thinking` | Show `<think>` reasoning blocks. |

## `tool_filter`

| Key | Type | Default | Env | Meaning |
|---|---|---|---|---|
| `tool_filter.timeout_s` | number | `10` | `AIA_TOOL_FILTER__TIMEOUT_S` | Seconds the chat tool filter may take per turn before it is skipped. |

## `sessions` — saved chats

| Key | Type | Default | Env | CLI | Meaning |
|---|---|---|---|---|---|
| `sessions.dir` | path | unset (`<paths.aia_dir>/sessions`) | `AIA_SESSIONS__DIR` | — | Directory of saved chat sessions, one `<name>.json` file each (with a `<name>.json.lock` used while saving). Used by `--session`, `--resume`, `--list-sessions`, `/new` and `/session save`. aia's own directory (unset: `<paths.aia_dir>/sessions`) is created 0700 and loses any group and other access on each save; a directory you name here is created 0700 if it does not exist, and otherwise left as it is. See [Saving and resuming conversations](../everyday/chat.md#saving-and-resuming-conversations). |

## `logger` — log destinations and levels {#logger}

aia keeps three logs: `aia` (aia itself), `llm` (requests to the model) and `mcp` (MCP connections).

| Key | Type | Default | Env |
|---|---|---|---|
| `logger.aia.file` | `STDOUT`, `STDERR` or a path | `STDERR` | `AIA_LOGGER__AIA__FILE` |
| `logger.aia.level` | `debug` … `fatal` | `warn` | `AIA_LOGGER__AIA__LEVEL` |
| `logger.aia.flush` | boolean | `true` | `AIA_LOGGER__AIA__FLUSH` |
| `logger.llm.file` | as above | `STDERR` | `AIA_LOGGER__LLM__FILE` |
| `logger.llm.level` | as above | `warn` | `AIA_LOGGER__LLM__LEVEL` |
| `logger.llm.flush` | boolean | `true` | `AIA_LOGGER__LLM__FLUSH` |
| `logger.mcp.file` | as above | `~/.config/aia/logs/mcp.log` | `AIA_LOGGER__MCP__FILE` |
| `logger.mcp.level` | as above | `warn` | `AIA_LOGGER__MCP__LEVEL` |
| `logger.mcp.flush` | boolean | `true` | `AIA_LOGGER__MCP__FLUSH` |
| `logger.mcp.server_stderr` | file path, `STDERR`, or `null` | `~/.config/aia/logs/mcp_servers.log` | `AIA_LOGGER__MCP__SERVER_STDERR` |

`--log-level` and `--log-to` override the level and file of all three at once. `flush: true` writes each entry immediately.

```yaml
logger:
  llm:
    file: ~/.config/aia/logs/llm.log
    level: info
```

## `pipeline`

| Key | Type | Default | Env | CLI |
|---|---|---|---|---|
| `pipeline` | list of prompt IDs | `[]` | `AIA_PIPELINE` | `-p`, `-n` |

Prompts to run in order. Usually given on the command line or in a prompt's front matter (`next:` / `pipeline:`). See [Pipelines](../prompts/pipelines.md).

## `registry`

| Key | Type | Default | Env | CLI | Meaning |
|---|---|---|---|---|---|
| `registry.refresh` | integer (days) | `7` | `AIA_REGISTRY__REFRESH` | `--refresh` | Days between refreshes of the model list in `<paths.aia_dir>/models.json`. `0` never refreshes. See [`--refresh`](cli.md#-refresh-days). |

## `require_libs`

| Key | Type | Default | Env | CLI |
|---|---|---|---|---|
| `require_libs` | list of gem/library names | `[]` | `AIA_REQUIRE_LIBS` (comma-separated) | `--rq`, `--require` |

Libraries loaded at startup — tool gems such as `shared_tools`, provider gems, or code your prompts use.

## `hooks`

| Key | Type | Default | Env | CLI |
|---|---|---|---|---|
| `hooks` | list of class names | `[]` | `AIA_HOOKS` (comma-separated) | `--hook` |

robot_lab hook handlers (`RobotLab::Hook` subclasses) registered for every robot aia runs. They are looked up after `require_libs` is loaded; a name that doesn't resolve, isn't a hook handler, or appears twice stops aia with a one-line error. See [Hooks](../extending/hooks.md).

```yaml
require_libs:
  - /Users/me/.config/aia/hooks/tool_audit.rb
hooks:
  - MyHooks::ToolAudit
```

## `mcp_servers`, `mcp_use`, `mcp_skip`

| Key | Type | Default | Env | CLI |
|---|---|---|---|---|
| `mcp_servers` | list of server definitions | `[]` | — | `--mcp FILE` adds to it |
| `mcp_use` | list of server names | unset (all) | `AIA_MCP_USE` (comma-separated) | `--mu`, `--mcp-use` |
| `mcp_skip` | list of server names | unset | `AIA_MCP_SKIP` (comma-separated) | `--ms`, `--mcp-skip` |

```yaml
mcp_servers:
  - name: filesystem
    command: npx
    args: ["-y", "@modelcontextprotocol/server-filesystem", "~/projects"]
  - name: docs
    url: https://mcp.example.com/mcp
    requires_approval: true
```

Each server has a `name` and either a `command` (with `args`, `env`) for a local stdio server or a `url` (with `headers` or `bearer_token`) for a Streamable HTTP server. Optional keys include `prefix`, `only`, `except`, `requires_approval`, `description` and `timeout`. All of them are explained in [MCP Servers](../extending/mcp.md).

## `paths`

| Key | Type | Default | Env | CLI | Meaning |
|---|---|---|---|---|---|
| `paths.aia_dir` | path | `~/.config/aia` | `AIA_PATHS__AIA_DIR` | — | aia's own directory. It holds the model list (`models.json`) and, unless `sessions.dir` is set, saved chat sessions (`sessions/`). Chat history falls back to `<aia_dir>/chat_history` when `output.history_file` is unset. |
| `paths.plugins_dir` | path | unset | `AIA_PLUGINS_DIR` | `--plugins-dir` | Directory of Ruby plugin files. See [Plugins](../prompts/plugins.md). |

## `model_aliases`, `model_switch_history`

| Key | Type | Default | Meaning |
|---|---|---|---|
| `model_aliases` | map | `{}` | Extra short names for `/model`, e.g. `writer: claude-sonnet-4-5`. Added to the built-in aliases (`sonnet`, `haiku`, `gpt4o`, `cheap`, `fast` …). |
| `model_switch_history` | `clean` \| `replay` \| `summarize` | `summarize` | What the new model gets when you switch models: a summary, every message re-sent, or nothing. Env: `AIA_MODEL_SWITCH_HISTORY`. |

## `concurrency` — parallel MCP servers

| Key | Type | Default | Env | CLI | Meaning |
|---|---|---|---|---|---|
| `concurrency.auto` | boolean | `false` | `AIA_CONCURRENCY__AUTO` | `--concurrent-auto` | Run independent MCP servers in parallel on every turn. |
| `concurrency.threshold` | integer | `2` | `AIA_CONCURRENCY__THRESHOLD` | — | Minimum number of independent server groups before running them in parallel. |
| `concurrency.mcp_timeout` | integer (seconds) | `120` | `AIA_CONCURRENCY__MCP_TIMEOUT` | — | Overall time allowed for connecting to all MCP servers at startup. Servers not connected by then are reported as failed and left out. |

## `robot` — robot guards {#robot}

Limits that robot_lab applies to every robot aia builds: the chief, the robots of a multi-model session, recruits, `/spawn` specialists, and the robots that `/verify`, `/decompose`, `/orchestrate`, `/delegate` and `/debate` use. Each robot keeps its own count, so a budget limits each robot separately, not the session as a whole. Every key is off until you set it.

| Key | Type | Default | Env | CLI | Meaning |
|---|---|---|---|---|---|
| `robot.auto_compact` | `none` \| `context_window` | `none` | `AIA_ROBOT__AUTO_COMPACT` | `--[no-]auto-compact` | `context_window` compresses older turns before a turn once the conversation fills `compact_threshold` of the model's context window. Recent turns, the system prompt and tool traffic are kept. `off`, `no` and `false` mean `none`. |
| `robot.compact_threshold` | float (0–1) | `0.80` | `AIA_ROBOT__COMPACT_THRESHOLD` | — | Fraction of the context window that triggers compaction. Only used when `auto_compact` is `context_window`. |
| `robot.context_window` | integer (tokens) | unset | `AIA_ROBOT__CONTEXT_WINDOW` | — | The context window to measure against. robot_lab takes the window from the model registry and assumes 200,000 tokens for a model it doesn't know, so a local model loaded with a small window (LM Studio, Ollama) never triggers compaction unless you set this. |
| `robot.max_tool_rounds` | integer | unset | `AIA_ROBOT__MAX_TOOL_ROUNDS` | `--max-tool-rounds N` | Tool calls one robot may make in one turn. One more stops the turn. aia then removes the stopped turn from that robot's conversation (the message that started it and the tool calls that never got a result, which would make the next request fail), keeping every earlier turn; only if that is not possible is the conversation cleared. Ask again if you still need the answer. |
| `robot.doom_loop_threshold` | integer | unset (robot_lab uses 3) | `AIA_ROBOT__DOOM_LOOP_THRESHOLD` | — | How many times a tool-call pattern may repeat before the model is warned, inside the tool result, to change approach. Detection is always on; this only tunes it. |
| `robot.token_budget` | integer | unset | `AIA_ROBOT__TOKEN_BUDGET` | `--token-budget N` | Input plus output tokens one robot may use. |
| `robot.cost_budget` | float (US dollars) | unset | `AIA_ROBOT__COST_BUDGET` | `--cost-budget DOLLARS` | Money one robot may spend. Needs pricing data for the model; a model with no pricing counts as free. |

The call that crosses a budget completes, and its answer is shown, saved to the output file and counted by `--tokens`, `--cost` and `/cost` like any other: for a chat turn, an `@name` turn, and a prompt or pipeline step. In a multi-model prompt or pipeline step, the over-budget robot's answer is shown labelled with its name and model (`**Ace** [gpt-4o]:`); the step still fails, so the other models' answers and the merged answer for that step are not shown. Inside a multi-model chat turn or a special mode (`/verify`, `/decompose`, `/debate`, `/spawn`, `/delegate`, `/orchestrate`), robot_lab replaces that robot's answer with its error, so only the notice below is shown. After that the robot refuses further requests. In chat, aia prints what was used against the limit and the session stays open. In a one-shot run aia exits with status 1 and a one-line error, after showing the answer.

Invalid values (an unknown `auto_compact` mode, a threshold outside 0–1, a budget that is zero or negative) stop aia at startup with a one-line error. `/config robot.KEY VALUE` checks the value the same way and refuses a bad one, and a prompt's front matter that changes a `robot:` key mid-session is checked when it is applied. `/config robot.KEY none` (or `off`, `nil`, `~`) removes a limit; for `auto_compact` it means `none`. An empty value, such as `AIA_ROBOT__TOKEN_BUDGET=`, means unset; `0` is still an error.

The one-line notes about `robot:` changes and about carrying the conversation over at `/model` go to stderr, so they stay out of piped output.

A changed `robot.*` key reaches robots built after the change. robot_lab offers no way to change these limits on a robot that is already running, so after `/config robot.token_budget 50000` the robots already in the conversation keep their old limit, and aia prints a one-line note naming the key; use `/model` to rebuild the crew. A session that has no conversation yet is rebuilt straight away, which is how `robot:` settings in a prompt's front matter reach the chief.

`/model` carries the conversation over as `model_switch_history` says. When the old chief's budget is used up it cannot write the summary, so aia carries the earlier messages over as they were and says so in one line; the same happens when a summary or replay fails. Rebuilding the crew also rebuilds the TrakFlow foreman, with a fresh budget.

## `learnings` — saved learnings {#learnings}

What happens to the learnings taught with [`/learn`](directives.md#learn). robot_lab adds every learning a robot holds to every message it sends that robot, so each one costs input tokens on every turn. See [Learnings](../everyday/chat.md#learnings-things-the-robots-should-keep-in-mind).

| Key | Type | Default | Env | CLI | Meaning |
|---|---|---|---|---|---|
| `learnings.enabled` | boolean | `false` | `AIA_LEARNINGS__ENABLED` | `--[no-]learnings` | Save each new learning and load the saved ones into the chief, the models of a multi-model session and recruits when they are built. A `/spawn` specialist gets the learnings its chief holds: the saved ones and those taught to the chief this session. The throwaway robots of the other special modes and the `/compact` summarizer get none. A one-shot run reads the saved learnings but never writes. When `false`, `/learn` still works for the session and nothing is read or written. |
| `learnings.scope` | `global` \| `project` \| `role` | `global` | `AIA_LEARNINGS__SCOPE` | `--learnings-scope SCOPE` | Which file: `global.md`; one file per project (`project-NAME-HASH.md`, keyed by the nearest directory holding `.git`, symlinks resolved, or the current directory outside a repository; each git worktree and submodule is a project of its own); or one per `--role` (`role-ID.md`, or `role-ID-HASH.md` when the role id has uppercase letters or characters that are not safe in a file name, or is longer than 40 characters; without a role aia notes that it uses `global.md`). File names are lowercase. |
| `learnings.max` | integer | `20` | `AIA_LEARNINGS__MAX` | — | Most learnings loaded and kept in one file. When a new one would go over, the oldest is dropped and `/learn` names it. A file edited by hand to hold more is loaded as its newest `max` entries, aia says so at startup, and the extra ones stay in the file until the next saved learning, which drops them and names each. `/forget` never drops anything else. |
| `learnings.dir` | path | unset (`<paths.aia_dir>/learnings`) | `AIA_LEARNINGS__DIR` | — | Directory of the learnings files. A relative path is taken from the current directory, as with the other path settings. |

Each file is Markdown, one `- ` bullet per learning, with continuation lines indented by two spaces; you can edit it by hand. aia creates the directory with mode 0700 and the files with mode 0600. Its own directory (`<paths.aia_dir>/learnings`) loses any group and other access whenever aia writes to it (it is never made writable); a directory you name with `learnings.dir` is created 0700 if it does not exist, and otherwise left as it is. A write holds a lock (`NAME.md.lock`, next to the file) so two aia sessions on the same scope keep each other's learnings, goes through a temp file that is synced and then renamed over the old one, and writes a symlinked file's target. A file that cannot be read (permissions, bytes that are not UTF-8) gives a one-line warning and loads nothing, and aia does not write to it while it cannot be read: `/learn` and `/forget` say `not saved: cannot read PATH (reason)`. A file repaired mid-session is used again. Blank lines inside a learning are dropped, so the text the robots get and the text in the file are the same.

Invalid values (an unknown scope, a `max` that is not a positive whole number, an `enabled` that is not true or false) stop aia at startup with a one-line error, and `/config` refuses them. These settings are read when aia starts: a change made with `/config` applies from the next session, and aia says so.

## `audit`, `memory`, `sandbox` — optional extension gems {#extension-gems}

Each of these turns on a robot_lab extension gem that is not installed with AIA. With the defaults nothing is loaded. When a setting is on and its gem is missing, AIA prints one line naming the gem and `gem install NAME`, and carries on without it, except for `sandbox.enabled`, where it stops. See [Optional extension gems](../extending/extension-gems.md).

| Key | Type | Default | Env | CLI | Meaning |
|---|---|---|---|---|---|
| `audit.db` | path | unset | `AIA_AUDIT__DB` | `--audit-db PATH` | SQLite file where `robot_lab-audit` records every robot run, LLM call and tool call, prompts and tool output included. Created mode 0600 in a 0700 directory. Empty or unset: no audit log. |
| `memory.durable` | boolean | `false` | `AIA_MEMORY__DURABLE` | `--[no-]durable-memory` | Give the robots of the conversation `robot_lab-durable`'s long-term memory tools and hook. Works alongside `learnings`, not instead. |
| `sandbox.enabled` | boolean | `false` | `AIA_SANDBOX__ENABLED` | `--[no-]sandbox` | Load `robot_lab-sandbox` and turn on robot_lab's sandbox for AgentSkill scripts. The limits are robot_lab's own `sandbox.*` settings. Stops AIA when the gem is missing. |

`skills.mode` is under [`skills`](#skills). Invalid values (a `memory.durable` or `sandbox.enabled` that is not true or false, an `audit.db` that is not a path, an unknown `skills.mode`) stop AIA at startup with a one-line error, and `/config` refuses them. These settings are read when AIA starts: a change made with `/config` applies from the next session, and AIA says so.

## `context_files`

| Key | Type | Default | Env |
|---|---|---|---|
| `context_files` | list of paths | `[]` | `AIA_CONTEXT_FILES` |

The context files for the run. aia fills it from the file names on the command line; anything you put here is sent in addition.

## `service`

| Key | Type | Default | Meaning |
|---|---|---|---|
| `service.name` | string | `aia` | Internal identifier. Leave it alone. |

---

## Front matter vs. config keys

A prompt's YAML front matter can change configuration for the run. The short forms `model`, `temperature`, `top_p`, `next`, `pipeline`, `shell` and `erb` sit at the top level; anything else goes under a `config:` section using the same section names as this page:


```yaml
---
config:
  output:
    file: review.md
  flags:
    tokens: true
---
```

Setting the same thing both ways (say `temperature:` and `config.llm.temperature:`) is an error, as is using both `next:` and `pipeline:`. See [Prompt Files](../prompts/prompt-files.md).

## See also

- [The Config File](../configuration/config-file.md)
- [Environment Variables](../configuration/environment.md)
- [Configuration Precedence](../configuration/precedence.md)
- [Command-Line Options](cli.md)
