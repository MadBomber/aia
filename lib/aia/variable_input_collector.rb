# lib/aia/variable_input_collector.rb

require 'json'
require 'fileutils'

module AIA
  class VariableInputCollector
    def initialize
      # No prompt dependency — just handles user input for parameter collection
    end

    # Ask for a value on the terminal. No terminal, Ctrl+D or an empty answer
    # falls back to the default, or raises when the parameter has none.
    def request_variable_value(variable_name:, default_value: nil)
      value = terminal? ? read_from_terminal(question_for(variable_name, default_value)) : nil
      return value unless value.nil? || value.empty?

      default_or_required(variable_name, default_value)
    end

    private

    # No terminal to ask (piped stdin with no /dev/tty): fall back to defaults.
    def terminal?
      $stdin.tty?
    end

    def question_for(variable_name, default_value)
      hint = default_value.nil? ? 'required' : default_value
      "Value for #{variable_name} (#{hint}): "
    end

    # One Reline round-trip. Returns the stripped answer, or nil on Ctrl+D.
    def read_from_terminal(question)
      Reline::HISTORY.clear
      Reline.output = $stdout
      original_prompt_proc = Reline.line_editor.prompt_proc

      begin
        Reline.readline(question, true)&.strip
      rescue Interrupt
        raise AIA::Error, "Variable input interrupted."
      ensure
        Reline.line_editor.prompt_proc = original_prompt_proc
      end
    end

    def default_or_required(variable_name, default_value)
      return default_value if default_value
      raise AIA::Error, "Parameter '#{variable_name}' is required."
    end
  end
end
