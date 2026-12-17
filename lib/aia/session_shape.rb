# frozen_string_literal: true

# lib/aia/session_shape.rb
#
# The structure a session file must have before aia restores it. JSON that
# parses but has the wrong shape (a String where the robots should be, a
# message that is not an object) is reported as one line naming the first
# problem, instead of failing later with a Ruby backtrace.
#
#   robots       object of objects; each robot's messages an array of
#                objects with a "role", its learnings an array of strings
#   checkpoints  object of objects; each checkpoint's messages an object
#                whose values are message arrays or {"prefix": N}

module AIA
  module SessionShape
    module_function

    # The first problem with +data+, or nil when its shape is right.
    #
    # @param data [Hash] a parsed session file
    # @return [String, nil]
    def problem(data)
      robots_problem(data['robots']) || checkpoints_problem(data.fetch('checkpoints', {}))
    end

    # @return [String, nil]
    def robots_problem(robots)
      return '"robots" is not an object' unless robots.is_a?(Hash)

      robots.each do |name, entry|
        found = robot_problem(entry)
        return "robot #{name.inspect}: #{found}" if found
      end
      nil
    end

    # @return [String, nil]
    def robot_problem(entry)
      return 'not an object' unless entry.is_a?(Hash)
      return '"learnings" is not a list of strings' unless strings?(entry.fetch('learnings', []))

      messages_problem(entry.fetch('messages', []))
    end

    # @return [String, nil]
    def messages_problem(messages)
      return '"messages" is not a list' unless messages.is_a?(Array)

      index = messages.index { !(it.is_a?(Hash) && it['role'].is_a?(String)) }
      index && "message #{index + 1} is not an object with a role"
    end

    # @return [String, nil]
    def checkpoints_problem(checkpoints)
      return '"checkpoints" is not an object' unless checkpoints.is_a?(Hash)

      checkpoints.each do |name, checkpoint|
        found = checkpoint_problem(checkpoint)
        return "checkpoint #{name.inspect}: #{found}" if found
      end
      nil
    end

    # @return [String, nil]
    def checkpoint_problem(checkpoint)
      return 'not an object' unless checkpoint.is_a?(Hash)

      slices = checkpoint.fetch('messages', {})
      return '"messages" is not an object' unless slices.is_a?(Hash)

      slices.each_value do |slice|
        found = slice_problem(slice)
        return found if found
      end
      nil
    end

    # A checkpoint's slice for one robot: a message list, or a prefix of
    # the robot's saved messages.
    #
    # @return [String, nil]
    def slice_problem(slice)
      return messages_problem(slice) unless slice.is_a?(Hash)

      slice['prefix'].is_a?(Integer) && !slice['prefix'].negative? ? nil : 'a prefix that is not a count'
    end

    # @return [Boolean]
    def strings?(list)
      list.is_a?(Array) && list.all?(String)
    end
  end
end
