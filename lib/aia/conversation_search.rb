# frozen_string_literal: true

# lib/aia/conversation_search.rb
#
# The work behind /search: find the messages in a robot's conversation that
# best match a query, using robot_lab's Robot#search_history (stemmed
# term-frequency cosine similarity, the classifier gem). Only the user's
# messages and the assistant's replies are listed; system prompts and tool
# traffic are left out. The search runs on the chief, or on a crew member
# named with a leading @name, matched the way MentionRouter matches it.

module AIA
  module ConversationSearch
    LIMIT     = 5
    OVERFETCH = 25 # system prompts and tool results are filtered out afterwards
    EXCERPT   = 100
    ROLES     = %i[user assistant].freeze
    USAGE     = 'Usage: /search QUERY  (or /search @NAME QUERY to search a crew member)'

    module_function

    # Run /search and describe the result.
    #
    # @param args [Array<String>] the query words, optionally led by @name
    # @param robots [Hash{String => RobotLab::Robot}] every robot in the session
    # @param chief [RobotLab::Robot] searched when no @name is given
    # @return [String]
    def call(args, robots:, chief:)
      robot, words = target(args, robots, chief)
      return robot if robot.is_a?(String)

      query = words.join(' ').strip
      return USAGE if query.empty?

      report(robot, query, hits(robot, query))
    rescue RobotLab::DependencyError => e
      "Error: #{e.message}"
    end

    # The robot to search and the query words: the crew member named by a
    # leading @name, else +chief+. A String in place of the robot is the
    # message for an unknown name.
    #
    # @return [Array(RobotLab::Robot, Array<String>), Array(String, nil)]
    def target(args, robots, chief)
      mention = args.first.to_s[/\A@(\w+)\z/, 1]
      return [chief, args] unless mention

      robot = robots.values.find { it.name.casecmp?(mention) }
      return [robot, args.drop(1)] if robot

      ["Unknown robot: @#{mention}  (available: #{robots.values.map(&:name).join(', ')})", nil]
    end

    # The best LIMIT user/assistant messages for +query+.
    #
    # @return [Array<RobotLab::Robot::HistorySearch::HistoryResult>]
    def hits(robot, query)
      robot.search_history(query, limit: OVERFETCH).select { ROLES.include?(it.role) }.first(LIMIT)
    end

    def report(robot, query, found)
      return "No messages in #{robot.name}'s conversation match \"#{query}\"." if found.empty?

      header = "Messages in #{robot.name}'s conversation matching \"#{query}\" (best first):"
      [header, *found.map { format_hit(it) }].join("\n")
    end

    # "  #12 [User] 0.42  the excerpt..." -- the number is the message's
    # position as /review shows it.
    def format_hit(hit)
      format('  #%<pos>d [%<role>s] %<score>.2f  %<text>s',
             pos: hit.index + 1, role: hit.role.to_s.capitalize, score: hit.score, text: excerpt(hit.text))
    end

    # +text+ on one line, cut to EXCERPT characters.
    def excerpt(text)
      line = text.to_s.gsub(/\s+/, ' ').strip
      line.length > EXCERPT ? "#{line[0, EXCERPT - 3]}..." : line
    end
  end
end
