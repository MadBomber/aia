# frozen_string_literal: true

# lib/aia/conversation_search.rb
#
# The work behind /search: find the messages in a robot's conversation that
# best match a query, scored the way robot_lab's Robot#search_history does
# it (stemmed term-frequency cosine similarity, the classifier gem, through
# RobotLab::TextAnalysis), but on each message's text without the learnings
# block robot_lab put in front of it (LearningsBlock): scored with the
# block, every user message would match the learnings' words. Only the
# user's messages and the assistant's replies are listed; system prompts and
# tool traffic are left out. The search runs on the chief, or on a crew member
# named with a leading @name, matched the way MentionRouter matches it.

module AIA
  module ConversationSearch
    LIMIT      = 5
    EXCERPT    = 100
    ROLES      = %i[user assistant].freeze
    MIN_LENGTH = RobotLab::Robot::HistorySearch::MIN_SCORE_LENGTH
    Hit        = RobotLab::Robot::HistorySearch::HistoryResult
    USAGE      = 'Usage: /search QUERY  (or /search @NAME QUERY to search a crew member)'

    module_function

    # Run /search and describe the result.
    #
    # @param args [Array<String>] the query words, optionally led by @name
    # @param robots [Hash{String => RobotLab::Robot}] every robot in the session
    # @param chief [RobotLab::Robot] searched when no @name is given
    # @return [String]
    def call(args, robots:, chief:)
      robot, words = target(args, robots, chief)
      query = words.join(' ').strip
      return USAGE if query.empty?

      report(robot, query, hits(robot, query))
    rescue RobotLab::DependencyError => e
      "Error: #{e.message}"
    end

    # The robot to search and the query words: the crew member named by a
    # leading @name, else +chief+ with every word. A leading @word that names
    # no robot ("/search @param docs") is part of the query.
    #
    # @return [Array(RobotLab::Robot, Array<String>)]
    def target(args, robots, chief)
      mention = args.first.to_s[/\A@(#{MentionRouter::MENTION_NAME})\z/, 1]
      robot   = mention && robots.values.find { it.name.casecmp?(mention) }
      robot ? [robot, args.drop(1)] : [chief, args]
    end

    # The best LIMIT user/assistant messages for +query+.
    #
    # @return [Array<RobotLab::Robot::HistorySearch::HistoryResult>]
    # @raise [RobotLab::DependencyError] without the classifier gem
    def hits(robot, query)
      RobotLab::TextAnalysis.require_classifier!
      wanted = vector(query)
      return [] if wanted.empty?

      found = Array(robot.messages).each_with_index.filter_map { |msg, index| hit(msg, index, wanted) }
      found.sort_by { -it.score }.first(LIMIT)
    end

    # The Hit for the message at +index+, scored on its text without the
    # learnings block; nil for other roles, short texts and no match.
    #
    # @return [Hit, nil]
    def hit(msg, index, wanted)
      role = msg.role
      return nil unless ROLES.include?(role)

      text = LearningsBlock.strip(msg.content.to_s)
      return nil if text.strip.length < MIN_LENGTH

      score = RobotLab::TextAnalysis.cosine_similarity(wanted, vector(text))
      score.zero? ? nil : Hit.new(text: text, role: role, score: score, index: index)
    end

    # The normalized stemmed term frequencies of +text+.
    def vector(text)
      RobotLab::TextAnalysis.l2_normalize(text.word_hash)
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
