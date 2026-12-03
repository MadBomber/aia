# frozen_string_literal: true

# lib/aia/session_kept.rb
#
# The saved robots a resume could not restore (a crewmate that cannot be
# recruited again, a robot whose model is no longer in --model), as they
# were in the file: their entries (messages, learnings, model), their
# slices of each checkpoint, and the checkpoints that hold only them (which
# /checkpoint cannot list, as none of their robots is running), each with
# its renumbered sequence. SessionRecorder writes them back unchanged on
# every save, so they stay in the file until a live robot of the same name
# takes their place or /clear clears the conversation.
#
# Immutable: #without returns a new value.

module AIA
  class SessionKept
    attr_reader :entries, :slices, :checkpoints

    # @param data [Hash] the loaded session
    # @param names [Array<String>] the robots that were not restored
    # @param numbers [Hash{String => Integer}] each checkpoint's sequence
    #   after the resume (SessionCheckpoints.numbering)
    # @return [SessionKept]
    def self.from(data, names, numbers = {})
      saved  = Hash(data['checkpoints'])
      whole  = whole_checkpoints(saved, names, numbers)
      slices = saved.except(*whole.keys).transform_values { Hash(it['messages']).slice(*names) }
      new(Hash(data['robots']).slice(*names), slices.reject { |_name, kept| kept.empty? }, whole)
    end

    # The checkpoints of +saved+ that hold only +names+, each with its
    # sequence from +numbers+ (the saved one when it has none there).
    #
    # @return [Hash{String => Hash}]
    def self.whole_checkpoints(saved, names, numbers)
      saved.each_with_object({}) do |(name, checkpoint), out|
        next unless only?(checkpoint, names)

        out[name] = checkpoint.merge('sequence' => numbers.fetch(name, checkpoint['sequence']))
      end
    end

    # True when +checkpoint+ holds messages of +names+ only.
    #
    # @param checkpoint [Hash] a saved checkpoint
    # @param names [Array<String>]
    # @return [Boolean]
    def self.only?(checkpoint, names)
      robots = Hash(checkpoint['messages']).keys
      !robots.empty? && (robots - names).empty?
    end

    # @param entries [Hash{String => Hash}] robot name => saved entry
    # @param slices [Hash{String => Hash}] checkpoint name => { robot name => saved slice }
    # @param checkpoints [Hash{String => Hash}] saved checkpoints holding only kept robots
    def initialize(entries = {}, slices = {}, checkpoints = {})
      @entries     = entries.freeze
      @slices      = slices.freeze
      @checkpoints = checkpoints.freeze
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
      whole  = @checkpoints.reject { |_name, checkpoint| Hash(checkpoint['messages']).keys.intersect?(names) }
      self.class.new(@entries.except(*names), slices, whole)
    end

    # +checkpoints+ (as SessionCheckpoints.to_h writes them) with the kept
    # robots' slices put back into the checkpoints that still exist, and the
    # checkpoints holding only kept robots added (a live checkpoint saved
    # under the same name since replaces one).
    #
    # @param checkpoints [Hash{String => Hash}]
    # @return [Hash{String => Hash}]
    def merge_slices(checkpoints)
      merged = checkpoints.to_h do |name, saved|
        kept = @slices[name]
        [name, kept ? saved.merge('messages' => kept.merge(saved['messages'])) : saved]
      end
      @checkpoints.merge(merged)
    end

    NONE = new
  end
end
