# frozen_string_literal: true

require_relative '../test_helper'
require 'json'
require 'stringio'

class JsonListingTest < Minitest::Test
  def test_document_wraps_the_payload_in_the_envelope
    text = AIA::JsonListing.document('list-roles', { roles: [] })
    assert text.end_with?("}\n")
    assert_equal({ 'schema_version' => 1, 'command' => 'list-roles', 'ok' => true, 'roles' => [] }, JSON.parse(text))
  end

  def test_document_is_pretty_printed
    assert_includes AIA::JsonListing.document('list-roles', { roles: [] }), %(\n  "schema_version": 1)
  end

  def test_error_document
    doc = JSON.parse(AIA::JsonListing.error_document('mcp-list', 'boom'))
    assert_equal({ 'schema_version' => 1, 'command' => 'mcp-list', 'ok' => false, 'error' => 'boom' }, doc)
  end

  def test_plain_converts_keys_dates_and_other_objects
    value = { a: [Date.new(2026, 1, 2), :sym, 1, 1.5, true, nil], 'b' => Time.utc(2026, 1, 2, 3, 4, 5) }
    assert_equal({ 'a' => ['2026-01-02', 'sym', 1, 1.5, true, nil], 'b' => '2026-01-02T03:04:05Z' },
                 AIA::JsonListing.plain(value))
  end

  def test_emit_writes_the_document_and_signals_early_exit
    out = StringIO.new
    result = AIA::JsonListing.emit('list-skills', out: out) { { skills: [{ id: 'x' }] } }

    assert_equal :early_exit, result
    assert_equal [{ 'id' => 'x' }], JSON.parse(out.string)['skills']
  end

  def test_emit_writes_an_error_document_and_raises_on_failure
    out = StringIO.new
    error = assert_raises(AIA::ListingError) do
      AIA::JsonListing.emit('list-tools', out: out) { raise AIA::MCPError, 'cannot connect' }
    end

    assert_equal 'list-tools failed: cannot connect', error.message
    assert_equal({ 'schema_version' => 1, 'command' => 'list-tools', 'ok' => false, 'error' => 'cannot connect' },
                 JSON.parse(out.string))
  end

  def test_emit_catches_load_errors
    out = StringIO.new
    assert_raises(AIA::ListingError) { AIA::JsonListing.emit('list-tools', out: out) { raise LoadError, 'no gem' } }
    assert_equal 'no gem', JSON.parse(out.string)['error']
  end

  def test_listing_error_is_an_aia_error
    assert_operator AIA::ListingError, :<, AIA::Error
  end
end
