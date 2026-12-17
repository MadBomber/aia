# lib/aia/errors.rb

module AIA
  # Base error class for all AIA errors
  class Error < StandardError; end

  # Raised for configuration validation failures
  class ConfigurationError < Error; end

  # Raised for prompt loading, parsing, or processing failures
  class PromptError < Error; end

  # Raised for RubyLLM::Tool loading or execution failures
  class ToolError < Error; end

  # Raised for MCP server connection or communication failures
  class MCPError < Error; end

  # Raised for LLM adapter failures (model setup, chat execution)
  class AdapterError < Error; end

  # Raised for directive parsing or execution failures
  class DirectiveError < Error; end

  # Raised for crew recruit/drop failures
  class CrewError < Error; end

  # Raised by a learnings store that will not write: its file exists but
  # could not be read, so writing would replace what is in it
  class LearningStoreError < Error; end

  # Raised when a quality gate blocks prompt execution
  class GateError < Error; end

  # Raised when all lead agents fail in LayeredOrchestrator
  class OrchestratorError < Error; end

  # Raised when all robots fail in a single DebateHandler round
  class DebateError < Error; end

  # Raised when all sub-tasks fail in SpecialModeHandler decompose mode
  class DecomposeError < Error; end

  # Raised when a robot's LLM call fails during a batch (non-chat) pipeline
  # step; robot_lab shields the exception into reply text, this surfaces it
  class LLMError < Error; end

  # Raised after a --json listing failed; the JSON error document is
  # already on stdout, so this only sets the exit status and stderr note
  class ListingError < Error; end
end
