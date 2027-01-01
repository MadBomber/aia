# frozen_string_literal: true

require 'delegate'

module AIA
  # SimpleFlow keeps all parallel results in the context, but only the last
  # one in the value Robot#call reads. Replace just that value for this task.
  # Delegate the rest so the network can still configure and retune the robot.
  class FanIn < SimpleDelegator
    def initialize(robot, sources:)
      super(robot)
      @sources = sources.map(&:to_sym)
    end

    def call(result)
      question = result.context.dig(:run_params, :message)
      answers = @sources.map do |name|
        "### #{name}\n#{answer_text(result.context[name])}"
      end
      message = "Question:\n#{question}\n\nAnswers:\n#{answers.join("\n\n")}"
      __getobj__.call(result.continue(message))
    end

    private

    # RobotLab also puts exception messages in #reply. Only a real response
    # has #raw. Keep the label but never send error details to another model.
    def answer_text(answer)
      text = answer.reply if answer&.raw
      text.to_s.strip.empty? ? '[no answer]' : text
    end
  end
end
