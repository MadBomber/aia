require_relative '../../test_helper'

class DirectivesCheckpointHelpersTest < Minitest::Test
  def setup
    @instance = AIA::ContextDirectives.new
  end

  def test_reset_clears_all_state
    @instance.checkpoint_store['test'] = { position: 1 }
    @instance.checkpoint_counter = 5
    @instance.last_checkpoint_name = 'test'

    @instance.reset!

    assert_empty @instance.checkpoint_store
    assert_equal 0, @instance.checkpoint_counter
    assert_nil @instance.last_checkpoint_name
  end

  def test_checkpoint_names_returns_keys
    @instance.checkpoint_store['alpha'] = { position: 1 }
    @instance.checkpoint_store['beta'] = { position: 2 }

    names = @instance.checkpoint_names
    assert_includes names, 'alpha'
    assert_includes names, 'beta'
    assert_equal 2, names.size
  end

  def test_checkpoint_names_empty
    assert_empty @instance.checkpoint_names
  end

  def test_checkpoint_positions_maps_positions_to_names
    @instance.checkpoint_store['a'] = { position: 1 }
    @instance.checkpoint_store['b'] = { position: 2 }
    @instance.checkpoint_store['c'] = { position: 1 }

    positions = @instance.checkpoint_positions
    assert_equal %w[a c], positions[1].sort
    assert_equal ['b'], positions[2]
  end

  def test_checkpoint_positions_empty
    assert_empty @instance.checkpoint_positions
  end

  def test_remove_checkpoints_after_removes_later_ones
    @instance.checkpoint_store['a'] = { position: 1 }
    @instance.checkpoint_store['b'] = { position: 3 }
    @instance.checkpoint_store['c'] = { position: 5 }

    removed = @instance.remove_checkpoints_after('a')
    assert_equal 2, removed
    assert_equal ['a'], @instance.checkpoint_names
  end

  def test_remove_checkpoints_after_goes_by_save_order_not_position
    # After /compact a later checkpoint can sit at a lower position.
    @instance.checkpoint_store['before'] = { position: 20 }
    @instance.checkpoint_store['pre-compact'] = { position: 30 }
    @instance.checkpoint_store['after'] = { position: 8 }

    removed = @instance.remove_checkpoints_after('pre-compact')
    assert_equal 1, removed
    assert_equal %w[before pre-compact], @instance.checkpoint_names
  end

  def test_remove_checkpoints_after_returns_zero_for_the_newest
    @instance.checkpoint_store['a'] = { position: 1 }
    @instance.checkpoint_store['b'] = { position: 1 }
    removed = @instance.remove_checkpoints_after('b')
    assert_equal 0, removed
    assert_equal 2, @instance.checkpoint_store.size
  end

  def test_find_previous_checkpoint_returns_nil_with_fewer_than_two
    assert_nil @instance.find_previous_checkpoint

    @instance.checkpoint_store['only'] = { position: 1 }
    assert_nil @instance.find_previous_checkpoint
  end

  def test_find_previous_checkpoint_returns_second_to_last
    @instance.checkpoint_store['first'] = { position: 1 }
    @instance.checkpoint_store['second'] = { position: 5 }
    @instance.checkpoint_store['third'] = { position: 10 }

    result = @instance.find_previous_checkpoint
    assert_equal 'second', result
  end

  def test_find_previous_checkpoint_with_two_checkpoints
    @instance.checkpoint_store['early'] = { position: 1 }
    @instance.checkpoint_store['late'] = { position: 10 }

    result = @instance.find_previous_checkpoint
    assert_equal 'early', result
  end

  def test_find_previous_checkpoint_goes_by_save_order
    @instance.checkpoint_store['first'] = { position: 20 }
    @instance.checkpoint_store['second'] = { position: 4 }
    @instance.checkpoint_store['third'] = { position: 9 }

    assert_equal 'second', @instance.find_previous_checkpoint
  end

  # The automatic /compact checkpoint does not move a bare /restore.
  def test_find_previous_checkpoint_skips_the_pre_compact_checkpoint
    @instance.checkpoint_store['one'] = { position: 4 }
    @instance.checkpoint_store['two'] = { position: 10 }
    @instance.checkpoint_store['pre-compact'] = { position: 16 }

    assert_equal 'one', @instance.find_previous_checkpoint
  end

  def test_find_previous_checkpoint_needs_two_besides_pre_compact
    @instance.checkpoint_store['one'] = { position: 4 }
    @instance.checkpoint_store['pre-compact'] = { position: 16 }

    assert_nil @instance.find_previous_checkpoint
  end

  # Order comes from the sequence number, not from where the entry sits in
  # the store (which a serialized store need not keep).
  def test_sequence_numbers_decide_the_order
    @instance.checkpoint_store['b'] = { position: 4, sequence: 2 }
    @instance.checkpoint_store['c'] = { position: 9, sequence: 3 }
    @instance.checkpoint_store['a'] = { position: 1, sequence: 1 }

    assert_equal 'b', @instance.find_previous_checkpoint
    assert_equal 2, @instance.remove_checkpoints_after('a')
    assert_equal ['a'], @instance.checkpoint_names
  end

  # Entries without a sequence number come first, in store order, and are
  # never compared with real sequence numbers.
  def test_entries_without_a_sequence_come_first_in_store_order
    @instance.checkpoint_store['x'] = { position: 1, sequence: 5 }
    @instance.checkpoint_store['y'] = { position: 2 }
    @instance.checkpoint_store['w'] = { position: 3, sequence: 2 }
    @instance.checkpoint_store['z'] = { position: 4 }

    assert_equal %w[y z w x], @instance.names_in_saved_order
  end

  def test_checkpoints_get_increasing_sequence_numbers
    chat = Struct.new(:messages).new([RubyLLM::Message.new(role: :user, content: 'hi')])

    @instance.save_checkpoint('one', { 'Tobor' => chat })
    @instance.save_checkpoint('two', { 'Tobor' => chat })
    @instance.save_checkpoint('one', { 'Tobor' => chat })

    assert_equal([2, 3], %w[two one].map { @instance.checkpoint_store[it][:sequence] })
  end

  def test_aliases_exist
    assert_respond_to @instance, :ckp
    assert_respond_to @instance, :cp
    assert_respond_to @instance, :context
    assert_respond_to @instance, :checkpoints
    assert_respond_to @instance, :find
  end
end
