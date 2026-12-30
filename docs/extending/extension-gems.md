# Optional extension gems

AIA's robots are [robot_lab](https://github.com/MadBomber/robot_lab) robots, and robot_lab has extension gems that add to what a robot can do. AIA can use four of them. None is installed with AIA and none is needed: with none of them installed, and none of the settings below turned on, AIA works exactly as it does without them, loads nothing extra and prints nothing extra.

| Gem | Turned on by | What it adds |
|---|---|---|
| `robot_lab-audit` | `audit.db` (`--audit-db PATH`) | A SQLite log of every robot run, LLM call and tool call |
| `robot_lab-document_store` | `/index` and `/recall`; `skills.mode: auto` | A document index for the session; skills matched to each message |
| `robot_lab-durable` | `memory.durable` (`--durable-memory`) | Knowledge the robots record and recall across sessions |
| `robot_lab-sandbox` | `sandbox.enabled` (`--sandbox`) | OS-level confinement for AgentSkill scripts |

Install a gem with `gem install NAME`. AIA loads it only when a setting asks for it, at startup (or, for `/index` and `/recall`, the first time you use one), and the chat banner's `Libs` line lists the ones it turned on.

When a setting asks for a gem that is not installed, AIA prints one line on stderr naming the setting, the gem and the command that installs it, and carries on without it:

```text
audit.db needs the robot_lab-audit gem, which could not be loaded: gem install robot_lab-audit. Continuing without the audit log.
```

The one exception is `sandbox.enabled`: there AIA stops, because carrying on would run skill scripts unconfined after you asked for them to be confined. If AIA runs under Bundler (a `Gemfile` of your own), only the Gemfile's gems can load, and the line says to add the gem there.

All four settings are read when AIA starts. `/config` checks a new value, and says the change applies from the next session.

## Audit log: `robot_lab-audit`

```bash
gem install robot_lab-audit
aia --chat --audit-db ~/.config/aia/audit.db
```

```yaml
# ~/.config/aia/aia.yml
audit:
  db: ~/.config/aia/audit.db
```

With `audit.db` set, AIA turns the gem on once, at startup, before any robot is built. Its hook goes on robot_lab's global hook registry, like the handlers of the [`hooks:`](hooks.md) list, so every robot AIA runs is recorded: the chief, crewmates and recruits, `/spawn` specialists, the robots of the special modes, and every robot of a rebuilt crew. Each run, LLM call and tool call becomes a row, with the robot's name, the input and output, any error and how long it took.

The file is created with mode 0600 in a directory created 0700 when it does not exist. **It holds your prompts, the models' answers and what every tool returned** (file contents, command output, web pages), so keep it private and delete it when you no longer need it. See [What aia writes to disk](../configuration/security.md#what-aia-writes-to-disk).

Read it with `sqlite3`:

```bash
sqlite3 ~/.config/aia/audit.db \
  "SELECT started_at, robot_name, event_type, tool_name, round(duration_ms) FROM audit_events ORDER BY id DESC LIMIT 20;"
sqlite3 ~/.config/aia/audit.db \
  "SELECT tool_name, count(*) FROM audit_events WHERE tool_name IS NOT NULL GROUP BY tool_name;"
```

The gem writes two tables, `audit_events` (one row per event) and `network_runs` (one per multi-model run). Don't also name `RobotLab::Audit::Hook` in `hooks:`: it is registered already, and AIA stops with a one-line error saying so.

## Document index: `robot_lab-document_store`

```bash
gem install robot_lab-document_store
```

```text
/index docs/**/*.md README.md
Document index: fastembed embeddings (BAAI/bge-small-en-v1.5), kept in memory for this session.
Indexed 12 files; the index holds 87 passages.
  docs/configuration/security.md (6 passages)
  ...
/recall how are API keys protected
Passages for "how are API keys protected" (shown, not sent; /recall --send QUERY sends them):
1. docs/configuration/security.md #1  score 0.71
   Protect your API keys ...
/recall --send how are API keys protected
```

[`/index PATH...`](../reference/directives.md#index) reads files and globs into an index, cut into passages of at most 1,500 characters at blank lines. Indexing a file again replaces its passages. It skips directories, missing files, files over 1 MB, empty or binary files, and text that is not UTF-8, and indexes at most 200 files at a time, naming each file it skipped and why. `/index` alone lists what the index holds.

[`/recall QUERY`](../reference/directives.md#recall) shows the five passages most like the query, with their file, passage number and score. Nothing is sent to the model. `/recall --send QUERY` sends those passages, in full, as your next message, the way `/skill` and `/webpage` send what they fetch.

The gem embeds passages with [fastembed](https://github.com/ankane/fastembed-ruby) (the `BAAI/bge-small-en-v1.5` model, downloaded once on first use and cached), so matches go by meaning; where fastembed cannot load it falls back to TF-IDF word overlap. The first `/index` or `/recall` says which.

Limits:

- The gem keeps the index in memory. It lasts as long as the AIA process: it survives `/model`, `/clear` and crew rebuilds, but it is gone when AIA exits and is not saved with `--session`. A saved session records which files were indexed, and resuming it names them in one line; index them again to `/recall` from them.
- Embedding happens on your machine; no passage is sent anywhere until you use `--send`.

## Skills matched to each message: `skills.mode: auto`

```bash
gem install robot_lab-document_store robot_lab-sandbox
aia --chat --skills-mode auto --sandbox
```

```yaml
skills:
  mode: auto      # inline (default) | auto
sandbox:
  enabled: true
```

In `inline` mode, the default, AIA pastes the skills you name with `--skill` into the system prompt, as it always has. In `auto` mode it still does that, and also hands every other skill in the skills directory to robot_lab, for the chief, the robots of a multi-model session and recruits. Before each message robot_lab compares the message with each skill's description (with the document store's embeddings) and, for a skill that matches closely enough, puts the skill's `SKILL.md` text in front of the system prompt and offers the scripts in its `scripts/` directory as tools, for that message only. At startup AIA prints how many skills it offered, the approval mode for their scripts, and whether the scripts are confined.

Skill scripts run code on your machine. AIA declares every skill script tool as needing approval, so [`tools.approval`](../configuration/security.md#tool-approval) decides whether one runs (`ask` by default). **Use `auto` with the sandbox** (below), so a script runs confined to what its skill declares; without it, scripts run unconfined.

Limits:

- robot_lab 0.6.2 reads AgentSkills from `~/.prompts/skills` only and has no setting to read them anywhere else. With `skills.dir` (`--skills-dir`) pointing elsewhere, AIA says so in one line and stays in `inline` mode.
- Without `robot_lab-document_store`, one line and `inline` mode.
- **`--allowed-tools` and `--rejected-tools` work on whole skills.** They apply to skill scripts by name, but robot_lab offers all of a matched skill's scripts or none, so a skill with any script the filters remove is not offered at all, and AIA names it in one line at startup.
- The robots of the special modes (`/spawn`, `/verify`, `/debate`, ...) don't get skills matched to their messages. Recruits do, as do the robots a resumed session, `/forget` or `/model` builds again; a recruit's own skills stay pasted into its system prompt and are not matched a second time.

## Sandbox: `robot_lab-sandbox`

```bash
gem install robot_lab-sandbox
aia --chat --sandbox
```

`sandbox.enabled: true` loads the gem at startup. It installs itself as robot_lab's runner for skill scripts and AIA turns on robot_lab's own `sandbox.enabled`. AIA also loads it when robot_lab's own config (`~/.config/robot_lab/config.yml`) already has `sandbox.enabled: true`.

It only affects **AgentSkill scripts**, the tools `skills.mode: auto` offers from a skill's `scripts/` directory. It does not confine AIA itself, your `--tools`, MCP servers, shell expansion in prompts or `/ruby`.

On macOS each script runs under `sandbox-exec` with a deny-by-default profile built from what the skill's `SKILL.md` declares, limited by robot_lab's ceiling: `sandbox.fs_read`, `sandbox.fs_write`, `sandbox.network` and `sandbox.timeout` in robot_lab's config (by default: read the current directory, write nothing, no network, 60 seconds). On other platforms the gem runs scripts unconfined and warns. AIA passes no limits of its own; set them in robot_lab's config.

If you turn it on and the gem is not installed, AIA stops with one line rather than run skill scripts unconfined.

## Durable memory: `robot_lab-durable`

!!! warning "Not exercised against a live database in this release"
    AIA's side of this integration was tested against a stand-in for the gem's API. robot_lab-durable keeps its knowledge in [HTM](https://github.com/madbomber/htm), which needs PostgreSQL with pgvector; that setup was not tested with AIA.

```bash
gem install robot_lab-durable
aia --chat --durable-memory
```

`memory.durable: true` loads the gem at startup. The robots that take part in the conversation (the chief, the robots of a multi-model session, recruits) get two tools, `robot_lab--recall_knowledge` and `robot_lab--record_knowledge`, and the gem's hook, which connects each robot to its long-term memory for each run. The robots decide when to record and when to recall. Throwaway robots (`/spawn`, `/verify`, the other special modes, the `/compact` summarizer) and the consensus synthesizer get neither.

It works alongside [saved learnings](../reference/config-keys.md#learnings), not instead of them: `/learn`, `/learnings` and `/forget` keep using the learnings file. The gem cannot list everything it holds or remove one entry, which `/learnings` and `/forget` need.

Configure HTM and its database as robot_lab-durable's README describes. If the gem cannot load or AIA cannot read the HTM database at startup, AIA prints one warning and skips the durable memory integration.

## See also

- [Hooks](hooks.md), for your own handlers around every robot
- [Security](../configuration/security.md)
- [Configuration Keys](../reference/config-keys.md#extension-gems)
