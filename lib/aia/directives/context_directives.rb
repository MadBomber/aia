# lib/aia/directives/context_directives.rb
#
# Checkpoint, restore, compact and search directives for managing
# conversation state. Uses RubyLLM's Chat.@messages as the source of truth for
# conversation history. /compact and /search delegate to ContextCompactor and
# ConversationSearch.

module AIA
  # :reek:TooManyMethods -- one method per context directive (/checkpoint, /restore, /clear, /review, /compact,
  #   /search, /checkpoints) plus the checkpoint-store helpers they share
  class ContextDirectives < Directive
    state_setting! :clear, :checkpoint, :ckp, :cp, :restore, :review, :context, :compact, :search, :find

    attr_accessor :checkpoint_store, :checkpoint_counter, :checkpoint_sequence, :last_checkpoint_name

    def initialize
      super
      reset!
    end

    def reset!
      @checkpoint_store     = {}
      @checkpoint_counter   = 0
      @checkpoint_sequence  = 0
      @last_checkpoint_name = nil
    end

    desc "Create a named checkpoint of the current context"
    def checkpoint(args, _unused = nil)
      name = args.join(' ').strip
      return reserved_name_error if name == ContextCompactor::CHECKPOINT

      if name.empty?
        @checkpoint_counter += 1
        name = @checkpoint_counter.to_s
      end

      chats = get_chats
      return "Error: No active chat sessions found." if chats.nil? || chats.empty?

      save_checkpoint(name, chats)
      @last_checkpoint_name = name

      puts "Checkpoint '#{name}' created at position #{@checkpoint_store[name][:position]}."
      ""
    end
    alias ckp checkpoint
    alias cp checkpoint

    desc "Restore context to a previous checkpoint"
    # :reek:TooManyStatements -- restore flow: name resolution, validation, per-chat message replacement, user feedback
    def restore(args, _unused = nil)
      name = args.empty? ? nil : args.join(' ').strip

      if name.nil? || name.empty?
        name = find_previous_checkpoint
        if name.nil?
          return "Error: No previous checkpoint to restore to."
        end
      end

      unless @checkpoint_store.key?(name)
        available = checkpoint_names.empty? ? "none" : checkpoint_names.join(', ')
        return "Error: Checkpoint '#{name}' not found. Available: #{available}"
      end

      checkpoint_data = @checkpoint_store[name]
      robots = get_robots

      return "Error: No active chat sessions found." if robots.nil? || robots.empty?

      checkpoint_data[:messages].each do |model_id, saved_messages|
        robot = robots[model_id]
        next unless robot

        # Without the learnings block: the robot puts its current learnings
        # in front of the next message, so a /forget stays forgotten.
        restored_messages = saved_messages.map { |msg| LearningsBlock.strip_message(deep_copy_message(msg)) }
        robot.replace_messages(restored_messages)
      end

      restored_position = checkpoint_data[:position]
      removed_count = remove_checkpoints_after(name)

      @last_checkpoint_name = name

      msg = "Context restored to checkpoint '#{name}' (position #{restored_position})."
      msg += " Removed #{removed_count} checkpoint(s) saved after it." if removed_count.positive?
      msg
    end

    desc "Clear the conversation context"
    def clear(args, _unused = nil)
      keep_system = !args.include?('--all')

      robots = get_robots
      return "Error: No active chat sessions found." if robots.nil? || robots.empty?

      robots.each_value do |robot|
        robot.clear_messages(keep_system: keep_system)
      end

      @checkpoint_store.clear
      @checkpoint_counter = 0
      @last_checkpoint_name = nil
      "Chat context cleared.#{dropped_kept_note}"
    end

    # A resumed session's robots that could not be restored go with /clear
    # (the conversation they belonged to is gone); say which, since the
    # user never saw them in this chat.
    #
    # @return [String] "" when there were none
    def dropped_kept_note
      names = defined?(SessionRecorder) ? Array(SessionRecorder.current&.forget_kept) : []
      names.empty? ? '' : " Also dropped saved robots that were not restored: #{names.join(', ')}."
    end

    desc "Display the current conversation context with checkpoint markers"
    def review(args, _unused = nil)
      chats = get_chats
      return "Error: No active chat sessions found." if chats.nil? || chats.empty?

      messages = chats.values.first&.messages || []
      print_review_header(chats, messages.size)

      positions = checkpoint_positions(messages)
      messages.each_with_index do |msg, index|
        print_checkpoint_marker(positions[index])
        print_review_message(msg, index)
      end
      print_checkpoint_marker(positions[messages.size])

      puts "=== End of Context ==="
      ""
    end
    alias context review

    desc "Shrink the conversation: drop or condense less relevant turns (--summary: replace it with one summary)"
    def compact(args, _unused = nil)
      robots = get_robots
      return "Error: No active chat sessions found." if robots.nil? || robots.empty?

      ContextCompactor.new(
        robots:     robots,
        summarizer: CompactionSummarizer.build,
        checkpoint: -> { save_checkpoint(ContextCompactor::CHECKPOINT, get_chats) }
      ).call(args)
    end

    desc "Search the conversation for messages matching a query (@NAME searches a crew member)"
    def search(args, _unused = nil)
      robots = get_robots
      return "Error: No active chat sessions found." if robots.nil? || robots.empty?

      ConversationSearch.call(args, robots: robots, chief: HistoryTransfer.chief_of(AIA.client))
    end
    alias find search

    desc "List all available checkpoints"
    def checkpoints_list(args, _unused = nil)
      if @checkpoint_store.empty?
        puts "No checkpoints available."
        return ""
      end

      puts "\n=== Available Checkpoints ==="
      @checkpoint_store.each do |name, data|
        created = data[:created_at]&.strftime('%H:%M:%S') || 'unknown'
        preview = data[:topic_preview]
        puts "  #{name}: position #{data[:position]}, created #{created}"
        if preview && !preview.empty?
          puts "    → \"#{preview}\""
        end
      end
      puts "=== End of Checkpoints ==="
      ""
    end
    alias checkpoints checkpoints_list

    # --- helpers (no desc → not registered as directives) ---

    def checkpoint_names
      @checkpoint_store.keys
    end

    def print_review_header(chats, total)
      puts "\n=== Chat Context (RubyLLM) ==="
      puts "Total messages: #{total}"
      puts "Context use: #{review_context_use}"
      puts "Models: #{chats.keys.join(', ')}"
      puts "Checkpoints: #{checkpoint_names.join(', ')}" if checkpoint_names.any?
      print_detached_checkpoints(chats.values.first&.messages || [])
      puts
    end

    # One line naming the checkpoints that are not part of the conversation
    # shown, which get no marker: it was changed after they were saved (by
    # /compact, /restore, /model's history hand-over, ...).
    def print_detached_checkpoints(messages)
      detached = checkpoint_names.reject { in_conversation?(@checkpoint_store[it], messages) }
      puts "Not in this conversation (it has changed since they were saved): #{detached.join(', ')}" if detached.any?
    end

    # Print the marker block when checkpoint names exist at this position.
    def print_checkpoint_marker(names)
      return unless names

      puts "📍 [Checkpoint: #{names.join(', ')}]"
      puts "-" * 40
    end

    def print_review_message(msg, index)
      puts "#{index + 1}. [#{msg.role.to_s.capitalize}]: #{format_message_content(msg)}"
      puts
    end

    # The context-use line for the robot whose conversation /review shows.
    def review_context_use
      ContextUsage.of(get_robots.values.first, AIA.config)
    end

    # { position => [names] } for the checkpoints that mark a point in
    # +messages+ (all of them when no messages are given).
    def checkpoint_positions(messages = nil)
      positions = {}
      @checkpoint_store.each do |name, data|
        next if messages && !in_conversation?(data, messages)

        pos = data[:position]
        positions[pos] ||= []
        positions[pos] << name
      end
      positions
    end

    # True when the conversation +data+ was saved from is the start of
    # +messages+, so its position marks a real point in it. A checkpoint
    # saved before /compact or /restore changed the conversation is not.
    def in_conversation?(data, messages)
      saved = data[:messages]&.values&.first
      return true unless saved
      return false if saved.size > messages.size

      saved.each_with_index.all? { |msg, i| same_message?(msg, messages[i]) }
    end

    # The learnings block in front of a user message is not part of it:
    # /forget carries messages over without it (see LearningsBlock).
    def same_message?(one, other)
      one.role == other.role && LearningsBlock.strip(one.content.to_s) == LearningsBlock.strip(other.content.to_s)
    end

    def reserved_name_error
      "Error: '#{ContextCompactor::CHECKPOINT}' is reserved for the checkpoint /compact saves; choose another name."
    end

    # Store a snapshot of every chat under +name+, with a sequence number
    # saying when it was saved (saving under an existing name renumbers it):
    # after /compact a later checkpoint can have a lower position than an
    # earlier one, so position no longer says which came first.
    #
    # @param name [String]
    # @param chats [Hash{String => RubyLLM::Chat}]
    def save_checkpoint(name, chats)
      first_chat_messages = chats.values.first&.messages || []
      @checkpoint_store.delete(name)
      @checkpoint_store[name] = {
        messages: chats.transform_values { |chat| chat.messages.map { |msg| deep_copy_message(msg) } },
        position: first_chat_messages.size,
        sequence: @checkpoint_sequence += 1,
        created_at: Time.now,
        topic_preview: extract_last_user_message(first_chat_messages)
      }
    end

    # Forget the checkpoints saved after +name+: restoring it abandons them.
    #
    # @return [Integer] how many were removed
    def remove_checkpoints_after(name)
      later = names_in_saved_order.drop_while { it != name }.drop(1)
      later.each { @checkpoint_store.delete(it) }
      later.size
    end

    # The checkpoint saved before the most recent one, for a bare /restore.
    # The automatic pre-compact checkpoint is not counted, so /compact does not
    # change where a bare /restore goes; /restore pre-compact undoes /compact.
    #
    # @return [String, nil] nil with fewer than two checkpoints
    def find_previous_checkpoint
      names = names_in_saved_order - [ContextCompactor::CHECKPOINT]
      names.size < 2 ? nil : names[-2]
    end

    # Checkpoint names, oldest first, by sequence number. Entries without
    # one (saved before sequence numbers existed) come first, in store order.
    def names_in_saved_order
      store = @checkpoint_store
      store.keys.sort_by.with_index do |name, index|
        sequence = store[name][:sequence]
        sequence ? [1, sequence] : [0, index]
      end
    end

    private

    # In v2, AIA.client is a RobotLab::Robot (single-model chat) or a
    # RobotLab::Network (crew / multi-model session). Returns a hash of
    # { name => Robot } either way, so clear/checkpoint/restore/review act
    # on every member robot's chat.
    def get_robots
      client = AIA.client
      return nil unless client

      return client.robots if client.respond_to?(:network?) && client.network?

      name = client.respond_to?(:name) ? client.name : "default"
      { name => client }
    end

    # Return { name => RubyLLM::Chat } for operations that need direct chat access.
    # Uses Robot#chat public API.
    def get_chats
      robots = get_robots
      return nil unless robots

      robots.transform_values(&:chat)
    end

    # A new message equal to +msg+, with its own tool-call objects (see
    # MessageCopy; not a deep copy of every string), that keeps tool calls, the tool-result id, thinking
    # text and signature, token counts, finish reason and the provider's raw
    # reasoning and content blocks, so a provider that needs the signed
    # reasoning of an earlier turn (Anthropic extended thinking) accepts a
    # /restore; a reply without text is copied too (see MessageCopy).
    def deep_copy_message(msg)
      MessageCopy.copy(msg)
    end

    def format_message_content(msg)
      if msg.tool_call?
        tool_names = msg.tool_calls.values.map(&:name).join(', ')
        "[Tool calls: #{tool_names}]"
      elsif msg.tool_result?
        result_preview = msg.content.to_s[0..50]
        "[Tool result for: #{msg.tool_call_id}] #{result_preview}..."
      else
        content = LearningsBlock.strip(msg.content.to_s)
        content.length > 150 ? "#{content[0..147]}..." : content
      end
    end

    def extract_last_user_message(messages, max_length: 70)
      return "" if messages.nil? || messages.empty?

      last_user_msg = messages.rfind { |msg| msg.role == :user }
      return "" unless last_user_msg

      content = LearningsBlock.strip(last_user_msg.content.to_s).strip
      content = content.gsub(/\s+/, ' ')
      content.length > max_length ? "#{content[0..(max_length - 4)]}..." : content
    end
  end
end
