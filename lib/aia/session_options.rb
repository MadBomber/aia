# frozen_string_literal: true

# lib/aia/session_options.rb
#
# Command-line handling for saved sessions, called from ConfigValidator:
# --list-sessions prints the saved sessions and exits; --session NAME and
# --resume are checked and --resume is turned into the name of the most
# recently updated session.

require_relative 'session_store'
require_relative 'session_serializer'

module AIA
  module SessionOptions
    module_function

    # --list-sessions: print every saved session.
    #
    # @param config [AIA::Config]
    # @param io [IO]
    # @return [Symbol, nil] :early_exit when the listing was printed
    def handle_list(config, io = $stdout)
      return nil unless config.respond_to?(:list_sessions) && config.list_sessions

      store = SessionStore.new(dir: SessionStore.dir_for(config))
      io.puts listing(store.summaries, store.dir)
      :early_exit
    end

    # Check --session/--resume and settle config.session_name.
    #
    # @param config [AIA::Config]
    # @raise [AIA::SessionError] for a bad combination, a bad name, or nothing to resume
    def prepare!(config)
      return unless config.respond_to?(:session_name)

      name   = config.session_name
      resume = config.resume_session
      return unless name || resume

      raise SessionError, "--session and --resume continue a chat; add --chat" unless config.flags.chat
      raise SessionError, "Use either --session NAME or --resume, not both" if name && resume

      config.session_name = name ? SessionStore.validate_name!(name) : most_recent!(config)
    end

    # @return [String] the most recently updated session's name
    # @raise [AIA::SessionError] when there is none
    def most_recent!(config)
      store = SessionStore.new(dir: SessionStore.dir_for(config))
      store.most_recent || raise(SessionError, "No saved session to resume in #{store.dir}")
    end

    # The --list-sessions table.
    #
    # @param summaries [Array<AIA::SessionStore::Summary>]
    # @param dir [String]
    # @return [String]
    def listing(summaries, dir)
      return "No saved sessions in #{dir}" if summaries.empty?

      width = [summaries.map { it.name.length }.max, 'NAME'.length].max
      rows  = summaries.map { listing_row(it, width) }
      [format("%-#{width}s  %-19s  %8s  %s", 'NAME', 'UPDATED', 'MESSAGES', 'MODELS'), *rows].join("\n")
    end

    # @param summary [AIA::SessionStore::Summary]
    # @param width [Integer] name column width
    # @return [String]
    # :reek:FeatureEnvy -- formats one summary's fields
    def listing_row(summary, width)
      name = summary.name.ljust(width)
      return "#{name}  (unreadable: #{summary.error})" if summary.error

      updated = SessionSerializer.parse_time(summary.updated_at)&.localtime&.strftime('%Y-%m-%d %H:%M:%S').to_s
      format("%s  %-19s  %8d  %s", name, updated, summary.message_count, summary.models.join(', '))
    end
  end
end
