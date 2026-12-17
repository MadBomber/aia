# frozen_string_literal: true

# lib/aia/json_listing.rb
#
# The --json form of the listing commands (--list-skills, --list-roles,
# --list-tools, --mcp-list). Every document is one JSON object:
#
#   { "schema_version": 1, "command": "list-skills", "ok": true, ...fields }
#   { "schema_version": 1, "command": "list-skills", "ok": false, "error": "..." }
#
# Only the document goes to stdout; progress and warnings stay on stderr.
# Bump SCHEMA_VERSION when a field is renamed or removed (adding one is not
# a breaking change).

require 'date'
require 'json'
require_relative 'errors'

module AIA
  module JsonListing
    module_function

    SCHEMA_VERSION = 1

    # Write the document for the payload the block builds to +out+. A
    # failure while building it writes an error document instead and raises
    # AIA::ListingError, so the run exits non-zero.
    #
    # @param command [String] e.g. "list-skills"
    # @return [Symbol] :early_exit
    def emit(command, out: $stdout)
      out.write(document(command, yield))
      :early_exit
    rescue StandardError, LoadError => e
      out.write(error_document(command, e.message))
      raise ListingError, "#{command} failed: #{e.message}"
    end

    # The success document: the envelope merged with +payload+.
    def document(command, payload)
      render(envelope(command, ok: true).merge(payload))
    end

    def error_document(command, message)
      render(envelope(command, ok: false).merge(error: message.to_s))
    end

    def envelope(command, ok:)
      { schema_version: SCHEMA_VERSION, command: command, ok: ok }
    end

    # Pretty-printed JSON ending in a newline.
    def render(hash)
      "#{JSON.pretty_generate(plain(hash))}\n"
    end

    # +value+ reduced to JSON types: string keys, ISO 8601 dates and times
    # (front matter may hold them), and strings for anything else.
    def plain(value)
      case value
      when Hash                              then value.to_h { |key, item| [key.to_s, plain(item)] }
      when Array                             then value.map { plain(it) }
      when String, Integer, Float, true, false, nil then value
      when Date, Time                        then value.iso8601
      else value.to_s
      end
    end
  end
end
