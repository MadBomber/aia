# Hooks

AIA's robots are [robot_lab](https://github.com/MadBomber/robot_lab) robots, and robot_lab calls **hooks** around what a robot does: each run, each LLM call, each tool call. A hook handler is a Ruby class. Name it in the `hooks:` config list (or with `--hook`) and AIA registers it for every robot it runs: the chief, crewmates and recruits, `/spawn` specialists, the robots of `/verify`, `/debate` and the other special modes, and the robots of a multi-model turn.

AIA registers the handlers once, at startup, on robot_lab's global hook registry rather than on the robots, so they keep working when the crew is rebuilt (`/model`, a `/config` change that needs new robots, `/forget`), for `/spawn` specialists that are spawned again, and after `/new` or a resumed session, without running twice.

Use hooks to audit tool calls, trace or time runs, send metrics somewhere, or anything else that should happen around every robot.

To watch what robots are doing without writing anything, run with `--verbose`: it turns on robot_lab's narrator, which prints a line before each LLM call and each tool call (see [`-v`, `--verbose`](../reference/cli.md#-v-no-verbose)).

## Writing a handler

A handler subclasses `RobotLab::Hook` and defines a class method for each hook it wants. A method it doesn't define is skipped.

| Hooks | Called |
|---|---|
| `before_run`, `after_run`, `on_error` | around every `robot.run`; `after_run` only when the run returns |
| `before_llm_generation`, `after_llm_generation` | around every LLM call, including each round of a tool loop |
| `before_tool_call`, `after_tool_call` | around every tool call, local or MCP |

Each method gets a context object. `ctx.local` is a small key-value store of the handler's own, shared between the `before_` and `after_` call of the same event. The robot_lab [hooks guide](https://github.com/MadBomber/robot_lab/blob/main/docs/guides/hooks.md) lists every hook and what its context carries.

Two rules:

- **Don't raise.** An exception from a hook fails the robot's run. Rescue inside the handler.
- **Be thread-safe.** Robots run in parallel threads (multi-model turns, `@crew`, `/debate`), so guard shared state such as a log file with a `Mutex`.

## Example: a tool-call auditor

This handler appends one JSON line per tool call to a log file: when, which robot, which tool, its arguments, whether it failed, and how long it took.

```ruby
# tool_audit.rb
require 'json'
require 'time'

module MyHooks
  class ToolAudit < RobotLab::Hook
    LOG  = File.expand_path(ENV.fetch('TOOL_AUDIT_LOG', '~/aia_tool_calls.jsonl'))
    LOCK = Mutex.new

    class << self
      def before_tool_call(ctx)
        ctx.local.started_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end

      def after_tool_call(ctx)
        write(
          time:  Time.now.utc.iso8601,
          robot: ctx.robot&.name,
          tool:  ctx.tool_name,
          mcp:   ctx.mcp?,
          args:  ctx.tool_args,
          error: ctx.tool_error&.message,
          ms:    elapsed_ms(ctx.local.started_at)
        )
      end

      private

      def elapsed_ms(started_at)
        return nil unless started_at

        ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_at) * 1000).round
      end

      def write(record)
        LOCK.synchronize { File.open(LOG, 'a') { |f| f.puts(JSON.generate(record)) } }
      rescue StandardError => e
        warn "ToolAudit: #{e.message}"
      end
    end
  end
end
```

Load the file with `--require` and register the class with `--hook`:

```bash
aia --chat --tools ~/my_tools --require ./tool_audit.rb --hook MyHooks::ToolAudit
```

or in the config file:

```yaml
require_libs:
  - /Users/me/.config/aia/hooks/tool_audit.rb
hooks:
  - MyHooks::ToolAudit
```

Each tool call then adds a line such as:

```json
{"time":"2026-12-02T15:04:05Z","robot":"Tobor","tool":"read_file","mcp":false,"args":{"path":"Gemfile"},"error":null,"ms":3}
```

A handler that ships in a gem works the same way: `--require the_gem --hook TheGem::SomeHook`.

## How the list is checked

AIA loads the `--require` libraries first, then looks up each name in `hooks:`. A name must be a Ruby constant path (`MyHooks::ToolAudit`); it is looked up, never evaluated. AIA stops with a one-line error, and registers none of the list, when a name:

| Problem | Error |
|---|---|
| isn't a constant path | `hooks: 'tool_audit' is not a Ruby class name` |
| names no loaded class | `hooks: class MyHooks::ToolAudit not found (load the file that defines it with --require)` |
| names something that isn't a `RobotLab::Hook` subclass | `hooks: MyHooks::Helper is not a robot_lab hook handler (subclass RobotLab::Hook)` |
| appears twice | `hooks: MyHooks::ToolAudit is listed more than once` |
| is already registered | `hooks: RobotLab::Narrator is already registered` (`--verbose` registers the narrator itself) |

## See also

- [`--hook`](../reference/cli.md#-hook-class) and [`hooks`](../reference/config-keys.md#hooks)
- [Tools](tools.md): giving the model new abilities, rather than watching what it does
