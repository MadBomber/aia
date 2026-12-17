<div align="center">
  <h1>AI Assistant (AIA)</h1>

  [![Gem Version](https://badge.fury.io/rb/aia.svg)](https://badge.fury.io/rb/aia)
  [![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)

  <img src="docs/assets/images/aia.png" alt="Robots waiter ready to take your order."><br />
  **The Prompt is the Code**<br />
  <p>New in 2.1: <a href="#coding-agents-as-models-claude-code-codex-copilot">coding agents as models</a>. Point <code>--model</code> at <code>claude_code/</code>, <code>codex/</code> or <code>copilot/</code> and the Claude Code, Codex or GitHub Copilot CLI answers your prompt, alone or as a member of a crew.</p>
</div>

---

AIA is a command-line utility that facilitates interaction with AI models through dynamic prompt management. It automates the management of pre-compositional prompts and executes generative AI commands with enhanced features including embedded directives, shell integration, embedded Ruby, history management, interactive chat, and prompt workflows.

AIA leverages the following Ruby gems:

- **[prompt_manager](https://github.com/madbomber/prompt_manager)** (via `pm`) to manage prompts,
- **[robot_lab](https://github.com/madbomber/robot_lab)** as the AI execution engine — builds single robots or multi-model networks,
- **[trak_flow](https://github.com/madbomber/trak_flow)** for task tracking and robot-to-robot delegation workflows,
- and can use the **[shared_tools gem](https://github.com/madbomber/shared_tools)** which provides a collection of common ready-to-use tool functions for use with LLMs that support tools.

For more information on AIA visit these locations:

- **[The AIA Docs Website](https://madbomber.github.io/aia)**<br />
- **[Blog Series on AIA](https://madbomber.github.io/blog/engineering/AIA-Philosophy/)**

## Why AIA?

| Feature | AIA | Other CLI AI Tools |
|---------|-----|--------------------|
| Multi-model comparison | Built-in — send one prompt to N models simultaneously | Usually single-model |
| Prompt management | File-based system with history, variables, and fuzzy search | Limited or none |
| Workflow pipelines | Native `--next` / `--pipeline` chaining | Manual chaining required |
| Local model support | Ollama and LM Studio out of the box | Varies |
| Coding agents as models | Claude Code, Codex and Copilot CLIs used like any other model, alone or in a crew | Not available |
| Tool integration | RubyLLM tools + MCP server ecosystem | Limited |
| Shell & ERB integration | Native — prompts are live Ruby/shell programs | External only |
| Agent orchestration | Debate, spawn, verify, decompose, delegate directives | Not available |
| Context checkpoints | Save, restore, and review conversation state | Not available |

---

## Quick Start

1. **Install AIA:**
   ```bash
   gem install aia
   ```

2. **Install dependencies:**
   ```bash
   brew install fzf
   ```

3. **Set an API key** for at least one provider (in your `~/.bashrc`, `~/.zshrc` or equivalent):
   ```bash
   export OPENAI_API_KEY="sk-..."
   # or ANTHROPIC_API_KEY, GEMINI_API_KEY, ...
   ```
   See [Connect a model provider](docs/getting-started/installation.md#connect-a-model-provider) for the full list of supported variables.

4. **Create your first prompt:**
   ```bash
   mkdir -p ~/.prompts
   echo "What is [TOPIC]?" > ~/.prompts/what_is.md
   ```

5. **Run your prompt:**
   ```bash
   aia what_is
   ```
   You'll be prompted to enter a value for `[TOPIC]`, then AIA will send your question to the AI model.

6. **Start an interactive chat:**
   ```bash
   aia --chat

   # Or use multiple models for comparison
   aia --chat -m gpt-4o-mini,gpt-3.5-turbo
   ```

```plain

       ,      ,        AIA v2.1.0 is Online
       (\____/)
        (_oo_)         Models: claude-sonnet-4-6
         (O)               DB: refreshed 2026-11-01 at 22:28
       __|||__    \)     Libs: ruby_llm v2.1.1, robot_lab v0.6.0, simple_flow v0.4.0, trak_flow v0.2.0, typed_bus v0.0.1
     [/ Tobor \]  /     Tools: none loaded
    / \_______/ \/        MCP: (none configured)
   /    /___\            Crew: @tobor
  (\   /_____\
     :::     :::
     :::     :::

Entering interactive chat mode...

```

---

## Concurrent Multi-Model Comparison

One of AIA's most powerful features is the ability to send a single prompt to multiple AI models simultaneously and compare their responses side-by-side—complete with token usage and cost tracking.

```bash
# Compare responses from 3 models with token counts and cost estimates
aia --chat -m gpt-4o,claude-sonnet-4-6,gemini-2.5-pro --tokens --cost
```

**Example output:**
```
You: What's the best approach for handling database migrations in a microservices architecture?

from: gpt-4o
Use a versioned migration strategy with backward compatibility...

from: claude-sonnet-4-6
Consider the Expand-Contract pattern for zero-downtime migrations...

from: gemini-2.5-pro
Implement a schema registry with event-driven synchronization...

┌─────────────────────────────────────────────────────────────────┐
│ Model               │ Input Tokens │ Output Tokens │ Cost      │
├─────────────────────────────────────────────────────────────────┤
│ gpt-4o              │ 156          │ 342           │ $0.0089   │
│ claude-sonnet-4-6   │ 156          │ 418           │ $0.0063   │
│ gemini-2.5-pro      │ 156          │ 387           │ $0.0041   │
└─────────────────────────────────────────────────────────────────┘
```

**Why this matters:**
- **Compare reasoning approaches** - See how different models tackle the same problem
- **Identify blind spots** - One model might catch something others miss
- **Cost optimization** - Find the best price/performance ratio for your use case
- **Consensus building** - Use `--consensus` to synthesize the best answer from all models

---

<!-- Tocer[start]: Auto-generated, don't remove. -->

## Table of Contents

  - [Installation & Prerequisites](#installation--prerequisites)
    - [Requirements](#requirements)
    - [Installation](#installation)
    - [Setup Shell Completion](#setup-shell-completion)
  - [Basic Usage](#basic-usage)
    - [Command Line Interface](#command-line-interface)
    - [Key Command-Line Options](#key-command-line-options)
    - [Directory Structure](#directory-structure)
  - [Configuration](#configuration)
    - [Essential Configuration Options](#essential-configuration-options)
    - [Configuration Precedence](#configuration-precedence)
    - [Configuration Methods](#configuration-methods)
    - [Complete Configuration Reference](#complete-configuration-reference)
  - [Advanced Features](#advanced-features)
    - [Prompt Directives](#prompt-directives)
      - [Model & Configuration](#model--configuration)
      - [Content & Data](#content--data)
      - [Execution & Code](#execution--code)
      - [Agent Orchestration](#agent-orchestration)
      - [Prompt Workflows](#prompt-workflows)
      - [Context & Checkpoints](#context--checkpoints)
      - [Learnings](#learnings)
      - [Status & Info](#status--info)
      - [TrakFlow](#trakflow)
      - [Configuration Directive Examples](#configuration-directive-examples)
      - [Dynamic Content Examples](#dynamic-content-examples)
      - [Context Management with Checkpoints](#context-management-with-checkpoints)
      - [Custom Directive Examples](#custom-directive-examples)
    - [Multi-Model Support](#multi-model-support)
      - [Basic Multi-Model Usage](#basic-multi-model-usage)
      - [Consensus Mode](#consensus-mode)
      - [Individual Responses Mode](#individual-responses-mode)
      - [Model Information](#model-information)
      - [@mention Routing](#mention-routing)
      - [Building a Crew at Runtime](#building-a-crew-at-runtime)
      - [Dynamic Model Switching](#dynamic-model-switching)
      - [Token Usage and Cost Tracking](#token-usage-and-cost-tracking)
    - [Local Model Support](#local-model-support)
      - [Ollama Integration](#ollama-integration)
      - [LM Studio Integration](#lm-studio-integration)
      - [Listing Local Models](#listing-local-models)
    - [Coding Agents as Models (Claude Code, Codex, Copilot)](#coding-agents-as-models-claude-code-codex-copilot)
    - [Shell Integration](#shell-integration)
    - [Embedded Ruby (ERB)](#embedded-ruby-erb)
    - [Prompt Sequences](#prompt-sequences)
      - [Using --next](#using---next)
      - [Using --pipeline](#using---pipeline)
      - [Example Workflow](#example-workflow)
    - [Roles and System Prompts](#roles-and-system-prompts)
    - [RubyLLM::Tool Support](#rubyllmtool-support)
    - [TrakFlow Task Integration](#trakflow-task-integration)
    - [MCP Server Configuration](#mcp-server-configuration)
      - [Configuration Format](#configuration-format)
      - [Configuration Options](#configuration-options)
      - [Example: GitHub MCP Server](#example-github-mcp-server)
      - [Example: Hierarchical Temporal Memory (HTM)](#example-hierarchical-temporal-memory-htm)
      - [Example: Multiple MCP Servers](#example-multiple-mcp-servers)
      - [Verifying MCP Server Configuration](#verifying-mcp-server-configuration)
      - [Troubleshooting MCP Servers](#troubleshooting-mcp-servers)
  - [Examples & Tips](#examples--tips)
    - [Practical Examples](#practical-examples)
      - [Code Review Prompt](#code-review-prompt)
      - [Meeting Notes Processor](#meeting-notes-processor)
      - [Documentation Generator](#documentation-generator)
      - [Multi-Model Decision Making](#multi-model-decision-making)
    - [Executable Prompts](#executable-prompts)
    - [Tips from the Author](#tips-from-the-author)
      - [The run Prompt](#the-run-prompt)
      - [The Ad Hoc One-shot Prompt](#the-ad-hoc-one-shot-prompt)
      - [Recommended Shell Setup](#recommended-shell-setup)
      - [Prompt Directory Organization](#prompt-directory-organization)
  - [Security Considerations](#security-considerations)
    - [Shell Command Execution](#shell-command-execution)
    - [Safe Practices](#safe-practices)
    - [Recommended Security Setup](#recommended-security-setup)
  - [Troubleshooting](#troubleshooting)
    - [Common Issues](#common-issues)
    - [Error Messages](#error-messages)
    - [Debug Mode and Log Level Options](#debug-mode-and-log-level-options)
    - [Performance Issues](#performance-issues)
  - [Development](#development)
    - [Testing](#testing)
    - [Building](#building)
    - [Architecture Notes](#architecture-notes)
  - [Contributing](#contributing)
    - [Reporting Issues](#reporting-issues)
    - [Development Setup](#development-setup)
    - [Areas for Improvement](#areas-for-improvement)
  - [Roadmap](#roadmap)
  - [License](#license)
  - [Articles on AIA](#articles-on-aia)

<!-- Tocer[finish]: Auto-generated, don't remove. -->

## Installation & Prerequisites

### Requirements

- **Ruby**: >= 4.0.9
- **External Tools**:
  - [fzf](https://github.com/junegunn/fzf) - Command-line fuzzy finder

### Installation

```bash
# Install AIA gem
gem install aia

# Install required external tools (macOS)
brew install fzf

# Install required external tools (Linux)
# Ubuntu/Debian
sudo apt install fzf

# Arch Linux
sudo pacman -S fzf
```

### Setup Shell Completion

Get completion functions for your shell:

```bash
# For bash users
aia --completion bash >> ~/.bashrc

# For zsh users
aia --completion zsh >> ~/.zshrc

# For fish users
aia --completion fish >> ~/.config/fish/config.fish
```

## Basic Usage

### Command Line Interface

```bash
# Basic usage
aia [OPTIONS] PROMPT_ID [CONTEXT_FILES...]

# Interactive chat session
aia --chat [--role ROLE] [--model MODEL]

# Use a specific model
aia --model gpt-4 my_prompt

# Specify output file
aia --output result.md my_prompt

# Use a role/system prompt
aia --role expert my_prompt

# Enable fuzzy search for prompts
aia --fuzzy
```

### Key Command-Line Options

| Option | Description | Example |
|--------|-------------|---------|
| `--chat` | Start interactive chat session | `aia --chat` |
| `--session NAME` | Save the chat as session NAME and continue it next time (needs `--chat`) | `aia --chat --session refactor` |
| `--resume` | Continue the most recently saved chat session (needs `--chat`) | `aia --chat --resume` |
| `--list-sessions` | List saved chat sessions and exit | `aia --list-sessions` |
| `--model MODEL` | Specify AI model(s) to use. Supports `MODEL[=ROLE]` syntax. A bare provider name (`claude_code`) means that provider's default model | `aia --model gpt-4o-mini,gpt-3.5-turbo` or `aia --model gpt-4o=architect,claude=security` |
| `--provider SLUG` | Provider for models named without a `provider/` prefix. Also re-points models from `AIA_MODEL` or the config file at this provider, keeping their names. Scopes `--list-models` | `aia --provider ollama -m llama3.2` |
| `--consensus` | Enable consensus mode for multi-model | `aia --consensus` |
| `--no-consensus` | Force individual responses | `aia --no-consensus` |
| `--role ROLE` | Use a role/system prompt (default for all models) | `aia --role expert` |
| `--list-roles` | List available role files | `aia --list-roles` |
| `--output FILE` | Specify output file | `aia --output results.md` |
| `--fuzzy` | Use fuzzy search for prompts | `aia --fuzzy` |
| `--tokens` | Display token usage in chat mode | `aia --chat --tokens` |
| `--cost` | Include cost calculations with token usage | `aia --chat --cost` |
| `--thinking` | Show raw reasoning blocks from local models (default: off) | `aia --chat --thinking -m ollama/qwen3:latest` |
| `--mcp-list` | List configured MCP servers and exit | `aia --mcp-list` |
| `--list-tools` | List available tools and exit | `aia --require shared_tools --list-tools` |
| `--json` | Print `--list-skills`, `--list-roles`, `--list-tools` or `--mcp-list` output as JSON | `aia --list-skills --json` |
| `--help` | Show complete help | `aia --help` |

### Directory Structure

```
~/.prompts/              # Default prompts directory
├── ask.md              # Simple question prompt
├── code_review.md      # Code review prompt
├── roles/              # Role/system prompts
│   ├── expert.md       # Expert role
│   └── teacher.md      # Teaching role
└── _prompts.log        # History log
```

## Configuration

### Essential Configuration Options

The most commonly used configuration options:

| Option | Default | Description |
|--------|---------|-------------|
| `model` | `gpt-4o-mini` | AI model to use |
| `prompts_dir` | `~/.prompts` | Directory containing prompts |
| `output` | `temp.md` | Default output file |
| `temperature` | `0.7` | Model creativity (0.0-1.0) |
| `chat` | `false` | Start in chat mode |

### Configuration Precedence

AIA determines configuration settings using this order (highest to lowest priority):

1. **Embedded config directives** (in prompt files): `/config model = gpt-4`
2. **Command-line arguments**: `--model gpt-4`
3. **Environment variables**: `export AIA_MODEL=gpt-4`
4. **Configuration files**: `~/.config/aia/aia.yml`
5. **Default values**: [defaults.yml](lib/aia/config/defaults.yml)

**Note:** When `-c` / `--config-file` is used, it replaces the user config and environment variables. Configuration resets to bundled defaults, then the specified file is applied, then CLI arguments take precedence.

**`--provider` sets the provider, not the model.** Models named with `--model` and no `provider/` prefix get it. Models that came from `AIA_MODEL` or a config file get it too, replacing their own prefix but keeping their names, because the command line outranks both. So `--provider claude_code` with `AIA_MODEL=lms/qwen3.8` exported asks Claude Code for a model named `qwen3.8`. To use a provider's default model, name the provider as the model: `--model claude_code` means `claude_code/default`.

### Configuration Methods

**Environment Variables:**
```bash
export AIA_MODEL=gpt-4
export AIA_PROMPTS__DIR=~/my-prompts
export AIA_LLM__TEMPERATURE=0.8
```

**Configuration File** (`~/.config/aia/aia.yml`):
```yaml
models:
  - name: gpt-4
prompts:
  dir: ~/my-prompts
llm:
  temperature: 0.8
flags:
  chat: false
```

**Embedded Directives** (in prompt files):
```
/config model = gpt-4
/config temperature = 0.8

Your prompt content here...
```

### Complete Configuration Reference

<details>
<summary>Click to view all configuration options</summary>

The configuration schema is defined in [defaults.yml](lib/aia/config/defaults.yml). Environment variables use the `AIA_` prefix with double underscores for nested keys.

**Mode & Display Flags:**

| Config Path | CLI Options | Default | Environment Variable |
|-------------|-------------|---------|---------------------|
| `flags.chat` | `--chat` | `false` | `AIA_FLAGS__CHAT` |
| `flags.fuzzy` | `-f`, `--fuzzy` | `false` | `AIA_FLAGS__FUZZY` |
| `flags.debug` | `-d`, `--debug` | `false` | `AIA_FLAGS__DEBUG` |
| `flags.verbose` | `-v`, `--verbose` | `false` | `AIA_FLAGS__VERBOSE` |
| `flags.tokens` | `--tokens` | `false` | `AIA_FLAGS__TOKENS` |
| `flags.cost` | `--cost` | `false` | `AIA_FLAGS__COST` |
| `flags.thinking` | `--[no-]thinking` | `false` | `AIA_FLAGS__THINKING` |
| `flags.consensus` | `--[no-]consensus` | `false` | `AIA_FLAGS__CONSENSUS` |
| `flags.speak` | `--speak` | `false` | `AIA_FLAGS__SPEAK` |
| `flags.shell` | | `true` | `AIA_FLAGS__SHELL` |
| `flags.erb` | | `true` | `AIA_FLAGS__ERB` |
| `flags.no_mcp` | `--no-mcp` | `false` | `AIA_FLAGS__NO_MCP` |

**Model & LLM Parameters:**

| Config Path | CLI Options | Default | Environment Variable |
|-------------|-------------|---------|---------------------|
| `models` | `-m`, `--model` | `gpt-4o-mini` | `AIA_MODEL` |
| `llm.temperature` | `-t`, `--temperature` | `0.7` | `AIA_LLM__TEMPERATURE` |
| `llm.max_tokens` | `--max-tokens` | `32767` | `AIA_LLM__MAX_TOKENS` |
| `llm.top_p` | `--top-p` | `~` (unset) | `AIA_LLM__TOP_P` |
| `llm.frequency_penalty` | `--frequency-penalty` | `0.0` | `AIA_LLM__FREQUENCY_PENALTY` |
| `llm.presence_penalty` | `--presence-penalty` | `0.0` | `AIA_LLM__PRESENCE_PENALTY` |

**Robot Guards** (each robot keeps its own count; see [`robot`](https://madbomber.github.io/aia/reference/config-keys/#robot)):

| Config Path | CLI Options | Default | Environment Variable |
|-------------|-------------|---------|---------------------|
| `robot.auto_compact` | `--[no-]auto-compact` | `none` | `AIA_ROBOT__AUTO_COMPACT` |
| `robot.compact_threshold` | | `0.80` | `AIA_ROBOT__COMPACT_THRESHOLD` |
| `robot.context_window` | | `~` (unset) | `AIA_ROBOT__CONTEXT_WINDOW` |
| `robot.max_tool_rounds` | `--max-tool-rounds` | `~` (unset) | `AIA_ROBOT__MAX_TOOL_ROUNDS` |
| `robot.doom_loop_threshold` | | `~` (robot_lab uses 3) | `AIA_ROBOT__DOOM_LOOP_THRESHOLD` |
| `robot.token_budget` | `--token-budget` | `~` (unset) | `AIA_ROBOT__TOKEN_BUDGET` |
| `robot.cost_budget` | `--cost-budget` | `~` (unset) | `AIA_ROBOT__COST_BUDGET` |

**Learnings** (see [`learnings`](https://madbomber.github.io/aia/reference/config-keys/#learnings)):

| Config Path | CLI Options | Default | Environment Variable |
|-------------|-------------|---------|---------------------|
| `learnings.enabled` | `--[no-]learnings` | `false` | `AIA_LEARNINGS__ENABLED` |
| `learnings.scope` | `--learnings-scope` | `global` | `AIA_LEARNINGS__SCOPE` |
| `learnings.max` | | `20` | `AIA_LEARNINGS__MAX` |
| `learnings.dir` | | `~` (`<paths.aia_dir>/learnings`) | `AIA_LEARNINGS__DIR` |

**Optional extension gems** (each needs its gem installed; see [Optional extension gems](https://madbomber.github.io/aia/extending/extension-gems/)):

| Config Path | CLI Options | Default | Environment Variable |
|-------------|-------------|---------|---------------------|
| `audit.db` | `--audit-db` | `~` (unset) | `AIA_AUDIT__DB` |
| `memory.durable` | `--[no-]durable-memory` | `false` | `AIA_MEMORY__DURABLE` |
| `sandbox.enabled` | `--[no-]sandbox` | `false` | `AIA_SANDBOX__ENABLED` |
| `skills.mode` | `--skills-mode` | `inline` | `AIA_SKILLS__MODE` |

**Prompts & Roles:**

| Config Path | CLI Options | Default | Environment Variable |
|-------------|-------------|---------|---------------------|
| `prompts.dir` | `--prompts-dir` | `~/.prompts` | `AIA_PROMPTS__DIR` |
| `prompts.extname` | | `.md` | `AIA_PROMPTS__EXTNAME` |
| `prompts.roles_prefix` | `--roles-prefix` | `roles` | `AIA_PROMPTS__ROLES_PREFIX` |
| `prompts.role` | `-r`, `--role` | | `AIA_PROMPTS__ROLE` |
| `prompts.system_prompt` | `--system-prompt` | | `AIA_PROMPTS__SYSTEM_PROMPT` |
| `pipeline` | `-p`, `--pipeline` | `[]` | |
| | `-n`, `--next` | | |

**Output & Files:**

| Config Path | CLI Options | Default | Environment Variable |
|-------------|-------------|---------|---------------------|
| `output.file` | `-o`, `--[no-]output` | `temp.md` | `AIA_OUTPUT__FILE` |
| `output.append` | `-a`, `--[no-]append` | `false` | `AIA_OUTPUT__APPEND` |
| `output.history_file` | `--history-file` | `~/.prompts/_prompts.log` | `AIA_OUTPUT__HISTORY_FILE` |
| `paths.aia_dir` | | `~/.config/aia` | `AIA_PATHS__AIA_DIR` |
| `sessions.dir` | | `~` (`<paths.aia_dir>/sessions`) | `AIA_SESSIONS__DIR` |
| | `-c`, `--config-file` | | |

**Audio & Image:**

| Config Path | CLI Options | Default | Environment Variable |
|-------------|-------------|---------|---------------------|
| `audio.voice` | `--voice` | `~` (system default) | `AIA_AUDIO__VOICE` |
| `audio.speak_command` | | `say` (macOS TTS) | `AIA_AUDIO__SPEAK_COMMAND` |
| `audio.speech_model` | `--sm`, `--speech-model` | `~` (unset) | `AIA_AUDIO__SPEECH_MODEL` |
| `audio.transcription_model` | `--tm`, `--transcription-model` | `~` (unset) | `AIA_AUDIO__TRANSCRIPTION_MODEL` |
| `image.size` | `--is`, `--image-size` | `1024x1024` | `AIA_IMAGE__SIZE` |
| `image.quality` | `--iq`, `--image-quality` | `standard` | `AIA_IMAGE__QUALITY` |
| `image.style` | `--style`, `--image-style` | `vivid` | `AIA_IMAGE__STYLE` |

**Tools & MCP:**

| Config Path | CLI Options | Default | Environment Variable |
|-------------|-------------|---------|---------------------|
| `tools.paths` | `--tools` | `[]` | `AIA_TOOLS__PATHS` |
| `tools.allowed` | `--at`, `--allowed-tools` | | `AIA_TOOLS__ALLOWED` |
| `tools.rejected` | `--rt`, `--rejected-tools` | | `AIA_TOOLS__REJECTED` |
| `mcp_servers` | | `[]` | |
| `mcp_use` | `--mu`, `--mcp-use` | | `AIA_MCP_USE` |
| `mcp_skip` | `--ms`, `--mcp-skip` | | `AIA_MCP_SKIP` |
| | `--mcp FILE` | | |
| | `--mcp-list` | | |
| `require_libs` | `--rq`, `--require` | `[]` | |
| `hooks` | `--hook` | `[]` | `AIA_HOOKS` |

**Logging:**

| Config Path | CLI Options | Default | Environment Variable |
|-------------|-------------|---------|---------------------|
| `logger.aia.level` | `--log-level` | `warn` | `AIA_LOGGER__AIA__LEVEL` |
| `logger.aia.file` | `--log-to` | `STDERR` | `AIA_LOGGER__AIA__FILE` |
| `logger.llm.level` | `--log-level` | `warn` | `AIA_LOGGER__LLM__LEVEL` |
| `logger.llm.file` | `--log-to` | `STDERR` | `AIA_LOGGER__LLM__FILE` |
| `logger.mcp.level` | `--log-level` | `warn` | `AIA_LOGGER__MCP__LEVEL` |
| `logger.mcp.file` | `--log-to` | `~/.config/aia/logs/mcp.log` | `AIA_LOGGER__MCP__FILE` |
| `registry.refresh` | `--refresh` | `7` (days) | `AIA_REGISTRY__REFRESH` |

**Utility:**

| CLI Options | Description |
|-------------|-------------|
| `--dump FILE` | Export current configuration to FILE and exit |
| `--completion SHELL` | Generate shell completion script (bash/zsh/fish) and exit |
| `--available-models [QUERY]` | List available models and exit |
| `--list-roles` | List available role files and exit |
| `--list-sessions` | List saved chat sessions and exit |
| `--list-tools` | List available tools and exit |
| `--json` | Print the listing options' output as JSON |
| `--version` | Show version and exit |
| `-h`, `--help` | Show help and exit |

</details>

## Advanced Features

### Prompt Directives

Directives are special commands in prompt files and chat sessions that begin with `/` and provide dynamic functionality.

#### Model & Configuration

| Directive | Aliases | Description | Example |
|-----------|---------|-------------|---------|
| `/config` | `/cfg` | View or set configuration values | `/config model = gpt-4` |
| `/model` | | View or change the active AI model | `/model gpt-4o` |
| `/temperature` | `/temp` | Set LLM temperature | `/temperature 0.3` |
| `/top_p` | `/topp` | Set LLM top_p | `/top_p 0.9` |

#### Content & Data

| Directive | Aliases | Description | Example |
|-----------|---------|-------------|---------|
| `/include` | | Insert file contents | `/include path/to/file.txt` |
| `/paste` | `/clipboard` | Insert clipboard contents | `/paste` |
| `/webpage` | `/web`, `/website` | Fetch and insert a webpage's text content | `/webpage https://example.com` |
| `/skill` | | Include an AIA skill from the skills directory | `/skill code-quality` |
| `/skills` | | List available AIA skills (supports search terms) | `/skills ruby -test` |
| `/index` | | Add files to the session's document index (needs `robot_lab-document_store`) | `/index docs/**/*.md` |
| `/recall` | | Show the indexed passages that best match a query; `--send` sends them | `/recall --send retry policy` |

#### Execution & Code

| Directive | Aliases | Description | Example |
|-----------|---------|-------------|---------|
| `/ruby` | `/rb` | Execute Ruby code (disabled by default; see note) | `/ruby puts "Hello World"` |
| `/say` | | Speak a string via text-to-speech | `/say Hello there` |
| `/concurrent` | `/conc` | Enable concurrent MCP for the next prompt | `/concurrent` |

> **Note:** `/ruby` (and `/rb`) is disabled by default because it executes arbitrary Ruby with full process privileges. Enable it by passing `--allow-ruby-eval` or by setting `flags: { allow_ruby_eval: true }` in `~/.config/aia/aia.yml`. When disabled, the directive prints an error and runs nothing.

#### Agent Orchestration

| Directive | Aliases | Description | Example |
|-----------|---------|-------------|---------|
| `/verify` | | Two independent answers + reconciliation; optional temperature delta spreads the verifiers; uses up to three configured models | `/verify 0.3` |
| `/decompose` | | Decompose prompt into **fully independent**, concurrent sub-tasks; runs normally if tasks cannot all run in parallel | `/decompose` |
| `/debate` | | Multi-round debate between robots | `/debate` |
| `/spawn` | | Spawn a specialist robot for a domain-specific question | `/spawn ruby-expert` |
| `/delegate` | `/del` | Delegate a subtask via TrakFlow | `/delegate` |

#### Prompt Workflows

Prompt sequencing is not driven by chat directives. Chain prompts with the
`next:` and `pipeline:` front-matter keys in a prompt file, or with the `-n`/
`--next` and `-p`/`--pipeline` command-line flags. See
[Prompt Sequences](#prompt-sequences).

#### Context & Checkpoints

| Directive | Aliases | Description | Example |
|-----------|---------|-------------|---------|
| `/checkpoint` | `/ckp`, `/cp` | Create a named context checkpoint | `/checkpoint save_point` |
| `/restore` | | Restore context to a previous checkpoint | `/restore save_point` |
| `/review` | `/context` | Display current context with checkpoint markers and context-window use | `/review` |
| `/checkpoints` | | List all available checkpoints | `/checkpoints` |
| `/clear` | | Clear conversation history and checkpoints | `/clear` |
| `/compact` | | Drop or condense less relevant turns; `--summary` replaces the conversation with one summary | `/compact --summary` |
| `/search` | `/find` | Find earlier messages matching a query | `/search retry backoff` |
| `/session` | | Show the saved session: file, message counts, checkpoints, last save; `/session save NAME` saves this conversation as a new session | `/session save refactor-b` |
| `/new` | | Start a fresh conversation saved as a new session | `/new parser-rewrite` |

#### Learnings

| Directive | Aliases | Description | Example |
|-----------|---------|-------------|---------|
| `/learn` | | Teach the chief (or `@name`, `@crew`) a note added to every message; saved across sessions with `--learnings` | `/learn Answer in metric units.` |
| `/learnings` | | List the learnings, numbered, saved or session-only | `/learnings` |
| `/forget` | | Remove a learning from the robots and the saved file | `/forget 2` or `/forget all` |

#### Status & Info

| Directive | Aliases | Description | Example |
|-----------|---------|-------------|---------|
| `/available_models` | `/models`, `/llms`, `/am`, `/available`, `/all_models` | List available models | `/available_models` |
| `/compare` | `/cmp` | Compare responses from multiple models | `/compare` |
| `/cost` | | Dump per-turn cost/token metrics as CSV | `/cost` |
| `/tools` | | Show available tools (optional name filter) | `/tools` or `/tools github` |
| `/mcp` | | Show MCP server connection status | `/mcp` |
| `/robots` | | Show active robot and network configuration | `/robots` |
| `/robot` | | Display ASCII robot art with version info | `/robot` |
| `/help` | | Show available directives | `/help` |

#### TrakFlow

| Directive | Aliases | Description | Example |
|-----------|---------|-------------|---------|
| `/tasks` | `/tf` | Show TrakFlow ready tasks | `/tasks` |
| `/plan` | | Create a TrakFlow plan from a description | `/plan` |
| `/task` | | Create a TrakFlow task | `/task` |

#### Configuration Directive Examples

```bash
# Set model and temperature for this prompt
/config model = gpt-4
/config temperature = 0.9

# Enable chat mode
/config chat = true

Your prompt content here...
```

#### Dynamic Content Examples

```bash
# Include file contents
/include ~/project/README.md

# Paste clipboard contents
/paste

# Insert shell command output via $(...) expansion
Recent commits: $(git log --oneline -10)

# Run Ruby code (requires --allow-ruby-eval or flags: { allow_ruby_eval: true })
/ruby require 'json'; puts JSON.pretty_generate({status: "ready"})

Analyze the above information and provide insights.
```

#### Context Management with Checkpoints

AIA provides powerful context management capabilities in chat mode through checkpoint and restore directives:

```bash
# Create a checkpoint with automatic naming (1, 2, 3...)
/checkpoint

# Create a named checkpoint
/checkpoint important_decision

# Restore to the last checkpoint
/restore

# Restore to a specific checkpoint
/restore important_decision

# View context with checkpoint markers
/context
```

**Example Chat Session:**
```
You: Tell me about Ruby programming
AI: Ruby is a dynamic programming language...

You: /checkpoint ruby_basics

You: Now explain object-oriented programming
AI: Object-oriented programming (OOP) is...

You: /checkpoint oop_concepts

You: Actually, let's go back to Ruby basics
You: /restore ruby_basics

You: /context
=== Chat Context ===
Total messages: 4
Checkpoints: ruby_basics, oop_concepts

1. [System]: You are a helpful assistant
2. [User]: Tell me about Ruby programming
3. [Assistant]: Ruby is a dynamic programming language...

📍 [Checkpoint: ruby_basics]
----------------------------------------
4. [User]: Now explain object-oriented programming
=== End of Context ===
```

**Key Features:**
- **Auto-naming**: Checkpoints without names use incrementing integers (1, 2, 3...)
- **Named checkpoints**: Use meaningful names like `/checkpoint before_refactor`
- **Default restore**: `/restore` without a name restores to the checkpoint before the most recent one
- **Context visualization**: `/context` shows checkpoint markers in conversation history
- **Clean slate**: `/clear` removes all context and checkpoints
- **Compaction**: `/compact` shrinks a long conversation (`--summary` replaces it with one summary); it saves a `pre-compact` checkpoint first, so `/restore pre-compact` undoes it
- **Search**: `/search QUERY` lists the earlier messages that best match a query
- **Saved with the session**: in a chat started with `--session NAME`, checkpoints are saved with the conversation and come back when you resume it

#### Custom Directive Examples

You can extend AIA with custom directives by subclassing `AIA::Directive`. Use `desc` before a method to register it as a directive. Aliases are detected automatically via `alias_method`.

```ruby
# examples/directives/timestamp_directive.rb
module AIA
  class CustomDirectives < Directive
    desc "Insert current timestamp (optional strftime format, default: %Y-%m-%d %H:%M:%S)"
    def timestamp(args = [], context_manager = nil)
      format = args.empty? ? '%Y-%m-%d %H:%M:%S' : args.join(' ')
      Time.now.strftime(format)
    end
  end
end
```

**Usage:** Use the `--tools` option to load a directive file or a directory of files:
```bash
# Load custom directive
aia --tools examples/directives/timestamp_directive.rb --chat

# Use the custom directive in chat mode
/timestamp
/timestamp %Y-%m-%d
```

### Multi-Model Support

AIA supports running multiple AI models simultaneously, allowing you to:
- Compare responses from different models
- Get consensus answers from multiple AI perspectives
- Leverage the strengths of different models for various tasks

#### Basic Multi-Model Usage

Specify multiple models using comma-separated values with the `-m` flag:

```bash
# Use two models
aia my_prompt -m gpt-4o-mini,gpt-3.5-turbo

# Use three models
aia my_prompt -m gpt-4o-mini,gpt-3.5-turbo,gpt-5-mini

# Works in chat mode too
aia --chat -m gpt-4o-mini,gpt-3.5-turbo
```

#### Consensus Mode

Use the `--consensus` flag to have the primary model (first in the list) synthesize responses from all models into a unified answer:

```bash
# Enable consensus mode
aia my_prompt -m gpt-4o-mini,gpt-3.5-turbo,gpt-5-mini --consensus
```

**Consensus Output Format:**
```
from: gpt-4o-mini (consensus)
Based on the insights from multiple AI models, here is a comprehensive answer that
incorporates the best perspectives and resolves any contradictions...
```

#### Individual Responses Mode

By default (or with `--no-consensus`), each model provides its own response:

```bash
# Default behavior - show individual responses
aia my_prompt -m gpt-4o-mini,gpt-3.5-turbo,gpt-5-mini

# Explicitly disable consensus
aia my_prompt -m gpt-4o-mini,gpt-3.5-turbo --no-consensus
```

**Individual Responses Output Format:**
```
from: gpt-4o-mini
Response from the first model...

from: gpt-3.5-turbo
Response from the second model...

from: gpt-5-mini
Response from the third model...
```

#### Model Information

View your current multi-model configuration using the `/model` directive:

```bash
# In any prompt file or chat session
/model
```

**Example Output:**
```
Multi-Model Configuration:
==========================
Model count: 3
Primary model: gpt-4o-mini (used for consensus when --consensus flag is enabled)
Consensus mode: false

Model Details:
--------------------------------------------------
1. gpt-4o-mini (primary)
2. gpt-3.5-turbo
3. gpt-5-mini
```

**Key Features:**
- **Primary Model**: The first model in the list serves as the consensus orchestrator
- **Concurrent Processing**: All models run simultaneously for better performance
- **Flexible Output**: Choose between individual responses or synthesized consensus
- **Error Handling**: Invalid models are reported but don't prevent valid models from working
- **Batch Mode Support**: Multi-model responses are properly formatted in output files

#### @mention Routing

Every chat session is a **crew** of robots (a single model is simply a crew of
one). The lead robot is the **chief**, and you can address other members
directly by prefixing a name with `@`:

```bash
aia --chat -m gpt-4o,claude-sonnet-4-6

# Address a specific robot in the crew
> @claude-sonnet-4-6 What do you think about this approach?

# Only the mentioned robot responds; the @mention is stripped from the prompt
```

Robot names are derived from the model name (recruited robots use the name you
give them). Use `/robots` to see the active crew and their `@mention` handles.

**Where** you place the mentions changes how they run:

```bash
# Leading address → concurrent: both run at once, replies render as they finish
> @gpt-4o @claude-sonnet-4-6 what are the trade-offs of optimistic locking?

# Body mention → sequential pipeline: each reply is shared into the others'
# context, so later robots build on earlier ones
> draft a plan @gpt-4o then have @claude-sonnet-4-6 poke holes in it

# @crew is a reserved handle that broadcasts to every member, concurrently
> @crew in one sentence, what is your specialty?
```

#### Building a Crew at Runtime

Add and remove members mid-session. Recruited robots persist for the session,
answer to `@name`, and inherit the chief's tools and MCP servers.

```bash
# Inherit the chief's model
/add_recruit researcher

# Explicit provider/model plus a system prompt (alias: /add)
/add_recruit critic anthropic/claude-sonnet-4-6 You are a ruthless design critic.

# A local member
/add_recruit local ollama/qwen3.6:latest You are concise and fast.

# Remove a member (alias: /drop); the chief cannot be dropped
/drop_recruit researcher
```

Unlike `/spawn` — a one-shot specialist for the next prompt only — recruited
members stay in the crew. See the [Crews guide](docs/extending/crews.md) for the
full picture.

#### Dynamic Model Switching

Switch models mid-session naturally — AIA detects the intent and rebuilds the robot with conversation history preserved:

```bash
> Switch to claude-sonnet-4-6
# AIA detects the model-change intent, rebuilds the robot,
# and transfers the full conversation history automatically.
```

Use `/model` to see or set the current model explicitly.

#### Token Usage and Cost Tracking

Monitor token consumption and estimate costs across all models with `--tokens` and `--cost`:

```bash
# Display token usage for each model
aia my_prompt -m gpt-4o,claude-sonnet-4-6 --tokens

# Include cost estimates (automatically enables --tokens)
aia my_prompt -m gpt-4o,claude-sonnet-4-6 --cost

# In chat mode with full tracking
aia --chat -m gpt-4o,claude-sonnet-4-6,gemini-2.5-pro --cost
```

**Token Usage Output:**
```
from: gpt-4o
Here's my analysis of the code...

from: claude-sonnet-4-6
Looking at this code, I notice...

Tokens: gpt-4o: input=245, output=312 | claude-sonnet-4-6: input=245, output=287
Cost: gpt-4o: $0.0078 | claude-sonnet-4-6: $0.0045 | Total: $0.0123
```

**Use Cases for Token/Cost Tracking:**
- **Budget management** - Monitor API costs in real-time during development
- **Model comparison** - Identify which models are most cost-effective for your tasks
- **Optimization** - Find the right balance between response quality and cost
- **Billing insights** - Track usage patterns across different model providers

### Local Model Support

AIA supports running local AI models through Ollama and LM Studio, providing privacy, offline capability, and cost savings.

#### Ollama Integration

[Ollama](https://ollama.ai) runs AI models locally on your machine.

```bash
# Install Ollama (macOS)
brew install ollama

# Pull a model
ollama pull llama3.2

# Use with AIA - prefix model name with 'ollama/'
aia --model ollama/llama3.2 my_prompt

# In chat mode
aia --chat --model ollama/llama3.2

# Combine with cloud models
aia --model ollama/llama3.2,gpt-4o-mini --consensus my_prompt
```

**Environment Variables:**
```bash
# Optional: Set custom Ollama API endpoint
export OLLAMA_API_BASE=http://localhost:11434/v1
```

**Reasoning models:** models such as `qwen3` stream their chain-of-thought
wrapped in `<think>...</think>` tags. AIA hides these by default; pass
`--thinking` to display the reasoning along with the answer:

```bash
aia --chat --thinking --model ollama/qwen3:latest
```

#### LM Studio Integration

[LM Studio](https://lmstudio.ai) provides a desktop application for running local models with an OpenAI-compatible API.

```bash
# 1. Install LM Studio from lmstudio.ai
# 2. Download and load a model in LM Studio
# 3. Start the local server in LM Studio

# Use with AIA - prefix model name with 'lms/'
aia --model lms/qwen/qwen3-coder-30b my_prompt

# In chat mode
aia --chat --model lms/your-model-name

# Mix local and cloud models
aia --model lms/local-model,gpt-4o-mini my_prompt
```

**Environment Variables:**
```bash
# Optional: Set custom LM Studio API endpoint (default: http://localhost:1234/v1)
export LMS_API_BASE=http://localhost:1234/v1
```

#### Listing Local Models

The `/available_models` directive (alias: `/models`) lists all models known to the system:

```bash
# In a prompt file or chat session
/available_models

# Or use the short alias
/models
```

**Benefits of Local Models:**
- 🔒 **Privacy**: No data sent to external servers
- 💰 **Cost**: Zero API costs after initial setup
- 🚀 **Speed**: No network latency
- 📡 **Offline**: Works without internet connection
- 🔧 **Control**: Full control over model and parameters

### Coding Agents as Models (Claude Code, Codex, Copilot)

An agent CLI can stand in for a model. With the matching
`ruby_llm-providers-*` gem installed, the provider prefix sends the prompt to
the agent's batch mode on stdin and reads its answer back from stdout. The
agent keeps its own tools, settings and MCP servers and works in the current
directory, so any aia prompt, pipeline or multi-model run can be driven by an
agent that reads and edits files.

| Prefix | Gem | CLI |
|---|---|---|
| `claude_code/` | `ruby_llm-providers-claude_code` | `claude -p` |
| `codex/` | `ruby_llm-providers-codex` | `codex exec` |
| `copilot/` | `ruby_llm-providers-copilot` | `copilot` (non-interactive) |

```bash
gem install ruby_llm-providers-claude_code

# The part after the slash is the agent's --model; a bare prefix means its default
aia --model claude_code/opus refactor_prompt
aia --model claude_code my_prompt

# --provider alone keeps the model name from AIA_MODEL or the config file and
# hands it to the agent; for the agent's default model use --model as above
aia --provider claude_code --model sonnet my_prompt

# Chat keeps the agent's session alive between turns (--resume)
aia --chat --model claude_code/sonnet

# Cross-vendor review: one agent implements, another reviews
aia --model claude_code/sonnet=implementer,codex/default=reviewer --consensus review_prompt

aia --list-models --provider claude_code
```

Because the agent brings its own tools, aia's `--tools` and MCP servers are
not attached to these robots (a one-line notice says so). Permissions, the
working directory, timeouts and extra CLI flags are set through the gem's
`RubyLLM.config.<provider>_*` options; see each gem's README.

### Shell Integration

AIA automatically processes shell patterns in prompts:

- **Environment variables**: `$HOME`, `${USER}`
- **Command substitution**: `$(date)`, `$(git branch --show-current)`

**Examples:**

```bash
# Dynamic system information
As a system administrator on a $(uname -s) platform, how do I optimize performance?

# Include file contents via shell
Here's my current configuration: $(cat ~/.bashrc | head -20)

# Use environment variables
My home directory is $HOME and I'm user $USER.
```

**Security Note**: Be cautious with shell integration. Review prompts before execution as they can run arbitrary commands.

### Embedded Ruby (ERB)

AIA supports full ERB processing in prompts for dynamic content generation:

```erb
<%# ERB example in prompt file %>
Current time: <%= Time.now %>
Random number: <%= rand(100) %>

<% if ENV['USER'] == 'admin' %>
You have admin privileges.
<% else %>
You have standard user privileges.
<% end %>

<%= AIA.config.model %> is the current model.
```

### Prompt Sequences

Chain multiple prompts for complex workflows:

#### Using --next

```bash
# Command line
aia analyze --next summarize --next report

# In prompt files (front-matter key)
# analyze.md front matter contains:   next: summarize
# summarize.md front matter contains: next: report
```

#### Using --pipeline

```bash
# Command line
aia research --pipeline analyze,summarize,report,present

# In a prompt file (front-matter key)
# research.md front matter contains:
#   pipeline: [analyze, summarize, report, present]
```

#### Example Workflow

**research.md:**
```
---
next: analyze
---
/config model = gpt-4

Research the topic: [RESEARCH_TOPIC]
Provide comprehensive background information.
```

**analyze.md:**
```
---
next: summarize
---
/config output = analysis.md

Analyze the research data and identify key insights.
```

**summarize.md:**
```
/config output = summary.md

Create a concise summary of the analysis with actionable recommendations.
```

### Roles and System Prompts

Roles define the context and personality for AI responses:

```bash
# Use a predefined role
aia --role expert analyze_code.rb

# Roles are stored in ~/.prompts/roles/
# expert.md might contain:
# "You are a senior software engineer with 15 years of experience..."
```

**Creating Custom Roles:**

```bash
# Create a code reviewer role
cat > ~/.prompts/roles/code_reviewer.md << EOF
You are an experienced code reviewer. Focus on:
- Code quality and best practices
- Security vulnerabilities
- Performance optimizations
- Maintainability issues

Provide specific, actionable feedback.
EOF
```

**Per-Model Roles** (Multi-Model Role Assignment):

Assign different roles to different models using inline `model=role` syntax:

```bash
# Different perspectives on the same design
aia --model gpt-4o=architect,claude=security,gemini=performance design_doc.md

# Output shows each model with its role:
# from: gpt-4o (architect)
# The proposed microservices architecture provides good separation...
#
# from: claude (security)
# I'm concerned about the authentication flow between services...
#
# from: gemini (performance)
# The database access pattern could become a bottleneck...
```

**Multiple Perspectives** (Same Model, Different Roles):

```bash
# Get optimistic, pessimistic, and realistic views
aia --model gpt-4o=optimist,gpt-4o=pessimist,gpt-4o=realist business_plan.md

# Output shows instance numbers:
# from: gpt-4o #1 (optimist)
# This market opportunity is massive...
#
# from: gpt-4o #2 (pessimist)
# The competition is fierce and our runway is limited...
#
# from: gpt-4o #3 (realist)
# Given our current team size, we should focus on MVP first...
```

**Mixed Role Assignment:**

```bash
# Some models with roles, some with default
aia --model gpt-4o=architect,claude,gemini=performance --role security design.md
# gpt-4o gets architect (inline)
# claude gets security (default from --role)
# gemini gets performance (inline)
```

**Discovering Available Roles:**

```bash
# List all available role files
aia --list-roles

# Output:
# Available roles in ~/.prompts/roles:
#   - architect
#   - performance
#   - security
#   - code_reviewer
#   - specialized/senior_architect  # nested paths supported
```

**Role Organization:**

Roles can be organized in subdirectories:

```bash
# Create nested role structure
mkdir -p ~/.prompts/roles/specialized
echo "You are a senior software architect..." > ~/.prompts/roles/specialized/senior_architect.md

# Use nested roles
aia --model gpt-4o=specialized/senior_architect design.md
```

**Using Config Files for Model Roles:**

Define model-role assignments in your config file (`~/.config/aia/aia.yml`) for reusable setups:

```yaml
# Array of hashes format (mirrors internal structure)
models:
  - name: gpt-4o
    role: architect
  - name: claude
    role: security
  - name: gemini
    role: performance

# Also supports models without roles
models:
  - name: gpt-4o
    role: architect
  - name: claude      # No role assigned
```

Then simply run:

```bash
aia design_doc.md  # Uses model configuration from config file
```

**Using Environment Variables:**

Set default model-role assignments via environment variable:

```bash
# Set in your shell profile (.bashrc, .zshrc, etc.)
export AIA_MODEL="gpt-4o=architect,claude=security,gemini=performance"

# Or for a single command
AIA_MODEL="gpt-4o=architect,claude=security" aia design.md
```

**Configuration Precedence:**

When model roles are specified in multiple places, the precedence is:

1. **Command-line inline** (highest): `--model gpt-4o=architect`
2. **Command-line flag**: `--model gpt-4o --role architect`
3. **Environment variable**: `AIA_MODEL="gpt-4o=architect"`
4. **Config file** (lowest): `models` array in `~/.config/aia/aia.yml`

### RubyLLM::Tool Support

AIA supports function calling through RubyLLM tools for extended capabilities:

```bash
# Load tools from directory
aia --tools ~/my-tools/ --chat

# Load specific tool files
aia --tools weather.rb,calculator.rb --chat

# Filter tools
aia --tools ~/tools/ --allowed-tools weather,calc
aia --tools ~/tools/ --rejected-tools deprecated
```

**Tool Examples:**
- `examples/tools/word_count_tool.rb` - a minimal `RubyLLM::Tool` to copy from
- `examples/plugins/` - ready-made tools (file search, search and replace, jq, git context, memory and more), loaded with `--plugins-dir`; see `examples/plugins/README.md`
- `examples/18_tools.sh` and `examples/19_local_tools.sh` - runnable demos

```bash
aia --tools examples/tools/word_count_tool.rb --chat
aia --plugins-dir examples/plugins --chat
```

**MCP Client Examples:**

MCP servers are loaded with `--mcp FILE` (or the `mcp_servers:` config key), not `--tools`:

```bash
aia --mcp examples/mcp/filesystem.json --chat
```

See [MCP Server Configuration](#mcp-server-configuration) below and `examples/20_mcp_servers.sh` for a runnable demo.

### TrakFlow Task Integration

AIA integrates with [TrakFlow](https://github.com/madbomber/trak_flow) for structured task tracking and robot-to-robot delegation.

```bash
# Create a plan from a description
> /plan Build a REST API with authentication

# View ready tasks
> /tasks

# Create an individual task
> /task Implement the login endpoint
```

Use `/delegate` to hand off a subtask to a specialist robot — AIA spawns the robot, routes the work, and reports results back into the conversation.

### MCP Server Configuration

AIA supports defining MCP (Model Context Protocol) servers directly in your configuration file. This allows MCP tools to be automatically loaded at startup without needing to specify them on the command line each time. When multiple MCP servers are configured, AIA connects to them **in parallel** (one thread per server) before the first robot is built, and every robot in the session shares those connections.

#### Configuration Format

Add MCP servers to your `~/.config/aia/aia.yml` file:

```yaml
mcp_servers:
  - name: "server-name"
    command: "server_command"
    args: ["arg1", "arg2"]
    timeout: 30000  # milliseconds (default: 30 seconds)
    env:
      ENV_VAR: "value"
```

#### Configuration Options

| Option | Required | Default | Description |
|--------|----------|---------|-------------|
| `name` | Yes | - | Unique identifier for the MCP server |
| `command` | Unless `url` | - | Executable command (absolute path or found in PATH) |
| `args` | No | `[]` | Array of command-line arguments |
| `timeout` | No | 30 seconds | Connection timeout; values of 1000 or more are milliseconds, smaller values are seconds |
| `env` | No | `{}` | Environment variables for the server process |
| `url` | No | - | Streamable HTTP endpoint, used instead of `command` (`headers:` and `bearer_token:` apply) |
| `prefix` | No | - | Prefix for the server's tool names, e.g. `github` turns `search` into `github_search`; needed when two servers offer a tool with the same name |
| `only` / `except` | No | - | Offer only these tools, or hide these tools |
| `requires_approval` | No | - | Tool names (or `true` for all) that need your approval before they run; see below |

#### Tool Approval and Input Requests

Tools listed in `requires_approval` pause before they run. MCP servers can also ask for input mid-call, such as a value to fill in or a page to visit to connect an account. The `tools.approval` setting (`--tool-approval`, `AIA_TOOLS__APPROVAL`) decides what happens:

| Mode | Behavior |
|------|----------|
| `ask` (default) | AIA shows the tool name and its arguments and asks `Allow it? [y/N]`, and asks for each value a server requests. With no terminal (piped or scripted runs) the call is refused. |
| `approve` | Every tool call that requires approval runs. Input requests are still asked on the terminal. |
| `deny` | Every such tool call is refused and every input request is declined. |

```yaml
mcp_servers:
  - name: "github"
    command: "github-mcp-server"
    args: ["stdio"]
    requires_approval: ["create_issue", "merge_pull_request"]
```

A refused call is reported back to the model as denied, so it can explain or try something else.

#### Example: GitHub MCP Server

The GitHub MCP server provides access to GitHub repositories, issues, pull requests, and more:

```yaml
# ~/.config/aia/aia.yml
mcp_servers:
  - name: "github"
    command: "github-mcp-server"
    args: ["stdio"]
    timeout: 15000
    env:
      GITHUB_PERSONAL_ACCESS_TOKEN: "ghp_your_token_here"
```

**Setup:**
```bash
# Install GitHub MCP server (macOS)
brew install github-mcp-server

# Or via npm
npm install -g @anthropic/github-mcp-server

# Set your GitHub token (recommended: use environment variable instead of config)
export GITHUB_PERSONAL_ACCESS_TOKEN="ghp_your_token_here"
```

#### Example: Hierarchical Temporal Memory (HTM)

[HTM](https://github.com/madbomber/htm) is database-backed long-term memory. Its MCP server ships in the `htm-cli` gem and is started with `htm mcp`, which talks over stdio. htm-cli 0.3.x runs against htm 0.3.x and installs it as a dependency.

```shell
gem install htm-cli

# Point HTM at a PostgreSQL database, then create its schema
export HTM_DATABASE__URL="postgresql://localhost:5432/htm_development"
htm db create
htm db setup
```

After upgrading htm, run `htm db migrate` to apply the new migrations. See the [HTM documentation](https://madbomber.github.io/htm) for database configuration and the environment variables HTM reads.

```yaml
# ~/.config/aia/aia.yml
mcp_servers:
  - name: "htm"
    command: "htm"
    args: ["mcp"]
    timeout: 30000
    env:
      HTM_DATABASE__URL: "postgresql://localhost:5432/htm_development"
```

The server's tools cover memories (`remember`, `recall`, `forget`), named entities, files, groups and tags, entity profiles, hygiene, the recall log and robot teams. The [MCP Server Guide](https://github.com/madbomber/htm-cli/blob/main/docs/mcp/server.md) in htm-cli lists every tool.

**Notes:**
- The `command` can be just the executable name if it's in your PATH
- AIA automatically resolves command paths, so you don't need absolute paths
- Environment variables in the `env` section are passed only to that MCP server process

#### Example: Multiple MCP Servers

You can configure multiple MCP servers to provide different capabilities:

```yaml
# ~/.config/aia/aia.yml
mcp_servers:
  - name: "github"
    command: "github-mcp-server"
    args: ["stdio"]
    env:
      GITHUB_PERSONAL_ACCESS_TOKEN: "ghp_your_token_here"

  - name: "htm"
    command: "htm"
    args: ["mcp"]
    timeout: 30000
    env:
      HTM_DATABASE__URL: "postgresql://localhost:5432/htm_development"

  - name: "filesystem"
    command: "filesystem-mcp-server"
    args: ["stdio", "--root", "/Users/me/projects"]
```

#### Verifying MCP Server Configuration

When MCP servers are configured, AIA lists them in the startup robot with each server's tool count in parentheses. Servers that failed to connect are named after `FAILED:`:

```
       ,      ,        AIA v2.1.0 is Online
       (\____/)
        (_oo_)         Models: claude-sonnet-4-6
         (O)               DB: refreshed 2026-11-01 at 22:28
       __|||__    \)     Libs: ruby_llm v2.1.1, robot_lab v0.6.0, simple_flow v0.4.0, trak_flow v0.2.0, typed_bus v0.0.1
     [/ Tobor \]  /     Tools: 109 tools loaded
    / \_______/ \/        MCP: github(42), brew(14), redis(53) | FAILED: filesystem
   /    /___\            Crew: @tobor
  (\   /_____\
     :::     :::
     :::     :::

Entering interactive chat mode...
```

Use the `/tools` directive in chat mode to see all available tools including those from MCP servers:

```bash
aia --chat
> /tools

Available Tools:
- github_create_issue: Create a new GitHub issue
- github_list_repos: List repositories for the authenticated user
- remember: Store information in HTM long-term memory with optional tags
- recall: Search and retrieve memories from HTM using semantic, full-text, or hybrid search
...

# Filter tools by name (case-insensitive)
> /tools github

Available Tools (filtered by 'github')
- github_create_issue: Create a new GitHub issue
- github_list_repos: List repositories for the authenticated user
```

#### Troubleshooting MCP Servers

If an MCP server fails to load, AIA will display a warning:

```
WARNING: MCP server 'github' command not found: github-mcp-server
WARNING: MCP server entry missing name or command: {...}
ERROR: Failed to load MCP server 'filesystem': Connection timeout
```

**Common Issues:**

| Problem | Solution |
|---------|----------|
| Command not found | Ensure the command is in your PATH or use absolute path |
| Connection timeout | Increase the `timeout` value |
| Missing environment variables | Add required env vars to the `env` section |
| Server hangs on startup | Check that all required environment variables are set |

**Debug Mode:**

Enable debug mode to see detailed MCP server loading information:

```bash
aia --debug --chat
```

**Shared Tools Collection:**
AIA can use the [shared_tools gem](https://github.com/madbomber/shared_tools) which provides a curated collection of commonly-used  tools (aka functions) via the --require option.

```bash
# Access shared tools automatically (included with AIA)
aia --require shared_tools/ruby_llm --chat

# To access just one specific shared tool
aia --require shared_tools/ruby_llm/edit_file --chat

# Combine with your own local custom RubyLLM-based tools
aia --require shared_tools/ruby_llm --tools ~/my-tools/ --chat
```

The above examples show the shared_tools being used within an interactive chat session.  They are also available in batch prompts as well using the same --require option.  You can also use the /ruby directive to require the shared_tools as well and using a require statement within an ERB block.

## Examples & Tips

For a hands-on introduction, see the [examples/](examples/) directory. It contains 20 progressive demo scripts that walk through AIA's batch mode features — from basic prompts through pipelines, multi-model comparison, tools, and MCP servers. Each script is self-contained and runnable with a local Ollama model.

### Practical Examples

#### Code Review Prompt
```bash
# ~/.prompts/code_review.md
/config model = gpt-4o-mini
/config temperature = 0.3

Review this code for:
- Best practices adherence
- Security vulnerabilities
- Performance issues
- Maintainability concerns

Code to review:
```

Usage: `aia code_review mycode.rb`

#### Meeting Notes Processor
```bash
# ~/.prompts/meeting_notes.md
/config model = gpt-4o-mini

Raw meeting notes:
/include [NOTES_FILE]

Please clean up and structure these meeting notes.
```

Usage: `aia meeting_notes --pipeline format,action_items`

#### Documentation Generator
```bash
# ~/.prompts/document.md
/config model = gpt-4o-mini

Ruby files: $(find [PROJECT_DIR] -name "*.rb" | head -10)

Generate documentation for the Ruby project shown above.
Include: API references, usage examples, and setup instructions.
```

#### Multi-Model Decision Making
```bash
# ~/.prompts/decision_maker.md
# Compare different AI perspectives on complex decisions

What are the pros and cons of [DECISION_TOPIC]?
Consider: technical feasibility, business impact, risks, and alternatives.

Analyze this thoroughly and provide actionable recommendations.
```

Usage examples:
```bash
# Get individual perspectives from each model
aia decision_maker -m gpt-4o-mini,gpt-3.5-turbo,gpt-5-mini --no-consensus

# Get a synthesized consensus recommendation
aia decision_maker -m gpt-4o-mini,gpt-3.5-turbo,gpt-5-mini --consensus

# Use with chat mode for follow-up questions
aia --chat -m gpt-4o-mini,gpt-3.5-turbo --consensus
```

### Executable Prompts

AIA auto-detects executable prompts by their shebang line (`#!`). Just add a shebang, make the file executable with `chmod +x`, and run it directly. No special flag is needed.

The option `--no-output` directs the output from the LLM to STDOUT so executable prompts can be good citizens on the *nix command line, receiving piped input via STDIN and sending output to STDOUT.

Create executable prompts:

**weather_report** (make executable with `chmod +x`):
```bash
#!/usr/bin/env aia --no-output
# Get current storm activity for the east and south coast of the US

Summarize the tropical storm outlook for the Atlantic, Caribbean Sea and Gulf of America.

/webpage https://www.nhc.noaa.gov/text/refresh/MIATWOAT+shtml/201724_MIATWOAT.shtml
```

Usage:
```bash
./weather_report
./weather_report | glow  # Render the markdown with glow
```

### Tips from the Author

#### The run Prompt
```bash
# ~/.prompts/run.md
# Desc: A configuration only prompt file for use with executable prompts
#       Put whatever you want here to setup the configuration desired.
#       You could also add a system prompt to preface your intended prompt
```

Usage: `echo "What is the meaning of life?" | aia`

#### The Ad Hoc One-shot Prompt
```bash
# ~/.prompts/ad_hoc.md
[WHAT_NOW_HUMAN]
```
Usage: `aia ad_hoc` - perfect for any quick one-shot question without cluttering shell history.

#### Recommended Shell Setup
```bash
# ~/.bashrc_aia
export AIA_PROMPTS__DIR=~/.prompts
export AIA_OUTPUT__FILE=./temp.md
export AIA_MODEL=gpt-4o-mini
export AIA_FLAGS__VERBOSE=true  # Shows spinner while waiting for LLM response

alias chat='aia --chat'
ask() { echo "$1" | aia --no-output; }
```

The `chat` alias and the `ask` function (shown above in HASH) are two powerful tools for interacting with the AI assistant. The `chat` alias allows you to engage in an interactive conversation with the AI assistant, while the `ask` function allows you to ask a question and receive a response. Later in this document the `run` prompt ID is discussed.  Besides using the run prompt ID here its also used in making executable prompt files.

#### Prompt Directory Organization
```
~/.prompts/
├── daily/           # Daily workflow prompts
├── development/     # Coding and review prompts
├── research/        # Research and analysis
├── roles/          # System prompts
└── workflows/      # Multi-step pipelines
```

## Security Considerations

### Shell Command Execution

**⚠️ Important Security Warning**

AIA executes shell commands and Ruby code embedded in prompts. This provides powerful functionality but requires caution:

- **Review prompts before execution**, especially from untrusted sources
- **Avoid storing sensitive data** in prompts (API keys, passwords)
- **Use parameterized prompts** instead of hardcoding sensitive values
- **Limit file permissions** on prompt directories if sharing systems

### Safe Practices

```bash
# ✅ Good: Use parameters for sensitive data
/config api_key = [API_KEY]

# ❌ Bad: Hardcode secrets
/config api_key = sk-1234567890abcdef

# ✅ Good: Validate shell commands
Files: $(ls -la /safe/directory)

# ❌ Bad: Never embed destructive commands — $(...) runs at render time.
# Escape with a backslash to keep a dangerous example literal: \$(rm -rf /)
```

### Recommended Security Setup

```bash
# Set restrictive permissions on prompts directory
chmod 700 ~/.prompts
chmod 600 ~/.prompts/*.md
```

## Troubleshooting

### Common Issues

**Prompt not found:**
```bash
# Check prompts directory
ls $AIA_PROMPTS__DIR

# Verify prompt file exists
ls ~/.prompts/my_prompt.md

# Use fuzzy search
aia --fuzzy
```

**Model errors:**
```bash
# List available models
aia --available-models

# Check model name spelling
aia --model gpt-4o  # Correct
aia --model gpt4    # Incorrect
```

**Shell integration not working:**
```bash
# Verify shell patterns
echo "Test: $(date)"  # Should show current date
echo "Home: $HOME"    # Should show home directory
```

**Configuration issues:**
```bash
# Dump current configuration to a file
aia --dump config_snapshot.yml

# Debug configuration loading
aia --debug my_prompt
```

### Error Messages

| Error | Cause | Solution |
|-------|-------|----------|
| "Prompt not found" | Missing prompt file | Check file exists and spelling |
| "Model not available" | Invalid model name | Use `--available-models` to list valid models |
| "Shell command failed" | Invalid shell syntax | Test shell commands separately first |
| "Configuration error" | Invalid config syntax | Check config file YAML syntax |

### Debug Mode and Log Level Options

AIA provides multiple log level options to control the verbosity of logging output. These options set the log level for all three loggers:
- **aia**: Used within the AIA codebase for application-level logging
- **llm**: Passed to the RubyLLM gem's configuration (`RubyLLM.logger`)
- **mcp**: MCP connection logging and `RobotLab.config.logger` (ruby_llm's own MCP client logs through `RubyLLM.logger`)

| Option | Description |
|--------|-------------|
| `-d, --debug` | Enable debug output (most verbose) and set all loggers to DEBUG level |
| `--no-debug` | Disable debug output |
| `--log-level LEVEL` | Set all loggers to LEVEL: `debug`, `info`, `warn` (default), `error` or `fatal` |
| `--log-to FILE` | Direct all loggers to FILE |

```bash
# Enable debug mode (most verbose - shows all log messages)
aia --debug my_prompt

# Combine with verbose for maximum output
aia --debug --verbose my_prompt

# Use info level for moderate logging
aia --log-level info my_prompt

# Use error level to only see errors and fatal messages
aia --log-level error my_prompt

# Use fatal level for minimal logging (only critical errors)
aia --log-level fatal --chat
```

**Log Level Hierarchy** (from most to least verbose):
1. **debug** - All messages including detailed debugging information
2. **info** - Informational messages and above
3. **warn** - Warnings, errors, and fatal messages (default)
4. **error** - Only errors and fatal messages
5. **fatal** - Only critical/fatal messages

### Performance Issues

**Slow model responses:**
- Try smaller/faster models: `--model gpt-4o-mini`
- Reduce max_tokens: `--max-tokens 1000`
- Use lower temperature for faster responses: `--temperature 0.1`

**Large prompt processing:**
- Break into smaller prompts using `--pipeline`
- Use `/include` selectively instead of large files
- Consider model context limits

## Development

### Testing

```bash
# Run unit tests
rake test

# Run integration tests
rake integration

# Run all tests with coverage
rake all_tests
open coverage/index.html
```

### Building

```bash
# Build the gem and install it locally
rake install

# Preview the documentation site, or build it into site/
mkdocs serve
mkdocs build

# Static code analysis
flay lib
flog lib
```

### Architecture Notes

AIA v2 is powered by the `robot_lab` gem. The v1 `RubyLLMAdapter` and `lib/aia/adapter/` layer have been removed.

- **`RobotFactory`** builds `RobotLab::Robot` or `RobotLab::Network` instances. Supports single-robot, parallel multi-model, consensus, and pipeline network modes.
- `robot_lab` uses `ruby_llm` internally for LLM provider access, so the full model ecosystem remains available.

**Prompt Variable Fallback:**
Variables are always parsed from prompt text when no `.json` history file exists, ensuring parameter prompting works correctly.

## Contributing

Bug reports and pull requests are welcome on GitHub at https://github.com/MadBomber/aia.

### Reporting Issues

When reporting issues, please include:
- AIA version: `aia --version`
- Ruby version: `ruby --version`
- Operating system
- Minimal reproduction example
- Error messages and debug output

### Development Setup

```bash
git clone https://github.com/MadBomber/aia.git
cd aia
bundle install
rake test
```

### Areas for Improvement

- Configuration UI for complex setups
- Better error handling and user feedback
- Performance optimization for large prompt libraries
- Enhanced security controls for shell integration

## Roadmap

- **Enhanced Search**: Restore full-text search within prompt files
- **UI Improvements**: Better configuration management for fzf and rg tools

## License

The gem is available as open source under the terms of the [MIT License](https://opensource.org/licenses/MIT).

## Articles on AIA

1. [The Philosophy of Prompt-Driven Development with AIA](https://madbomber.github.io/blog/engineering/AIA-Philosophy/)
2. [Mastering AIA's Batch Mode: From Simple Questions to Complex Workflows](https://madbomber.github.io/blog/engineering/AIA-Batch-Mode/)
3. [Building AI Workflows: AIA's Prompt Sequencing and Pipelines](https://madbomber.github.io/blog/engineering/AIA-Workflows/)
4. [Interactive AI Sessions: Mastering AIA's Chat Mode](https://madbomber.github.io/blog/engineering/AIA-Chat-Mode/)
5. [From Dynamic Prompts to Advanced Tool Integration](https://madbomber.github.io/blog/engineering/AIA-Advanced-Tool-Integration/)
