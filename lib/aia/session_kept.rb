# frozen_string_literal: true

# lib/aia/session_kept.rb
#
# The saved robots a resume could not restore (a crewmate that cannot be
# recruited again, a robot whose model is no longer in --model), as they
# were in the file: their entries (messages, learnings, model) and their
# slices of each checkpoint. SessionRecorder writes them back unchanged on
# every save, so they stay in the file until a live robot of the same name
# takes their place or /clear clears the conversation.
#
# Immutable: #without returns a new value.

module AIA
  class SessionKept
    attr_reader :entries, :slices

    # @param data [Hash] the loaded session
    # @param names [Array<String>] the robots that were not restored
    # @return [SessionKept]
    def self.from(data, names)
      slices = Hash(data['checkpoints']).to_h do |checkpoint, saved|
        [checkpoint, Hash(saved['messages']).slice(*names)]
      end
      new(Hash(data['robots']).slice(*names), slices.reject { |_name, kept| kept.empty? })
    end

    # @param entries [Hash{String => Hash}] robot name => saved entry
    # @param slices [Hash{String => Hash}] checkpoint name => { robot name => saved slice }
    def initialize(entries = {}, slices = {})
      @entries = entries.freeze
      @slices  = slices.freeze
    end

    # @return [Array<String>]
    def names
      @entries.keys
    end

    # @return [Boolean]
    def empty?
      @entries.empty?
    end

    # This value without the robots +names+.
    #
    # @param names [Array<String>]
    # @return [SessionKept]
    def without(names)
      return self unless self.names.intersect?(names)

      slices = @slices.transform_values { it.except(*names) }.reject { |_name, kept| kept.empty? }
      self.class.new(@entries.except(*names), slices)
    end

    # +checkpoints+ (as SessionCheckpoints.to_h writes them) with the kept
    # robots' slices put back into the checkpoints that still exist.
    #
    # @param checkpoints [Hash{String => Hash}]
    # @return [Hash{String => Hash}]
    def merge_slices(checkpoints)
      checkpoints.to_h do |name, saved|
        kept = @slices[name]
        [name, kept ? saved.merge('messages' => kept.merge(saved['messages'])) : saved]
      end
    end

    NONE = new
  end
end
