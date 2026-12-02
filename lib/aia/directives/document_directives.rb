# frozen_string_literal: true

# lib/aia/directives/document_directives.rb
#
# /index and /recall: a document index for this session, kept by the
# optional robot_lab-document_store gem (see DocumentIndex).
#
#   /index PATH...         add files (globs work); /index alone lists them
#   /recall QUERY          show the best passages; nothing is sent
#   /recall --send QUERY   show them and send them to the model, the way
#                          /skill and /webpage send what they fetch
#
# /index only reports, so it is shown and not sent. /recall shows its
# matches itself and returns nothing, unless --send asks for the passages
# to be returned: what a directive returns is what ChatLoop sends.

require_relative '../document_index'
require_relative '../document_report'

module AIA
  class DocumentDirectives < Directive
    SEND_FLAG = '--send'

    state_setting! :index

    desc "Add files to the document index for /recall (globs such as docs/**/*.md work); " \
         "/index alone lists them. Usage: /index PATH..."
    def index(args = [], _unused = nil)
      return DocumentIndex::OUTCOME unless DocumentIndex.ready?
      return DocumentReport.listing(DocumentIndex.sources) if args.empty?

      result = DocumentIndex.index(args)
      DocumentReport.indexed(result, total: DocumentIndex.size)
    end

    desc "Search the document index: show the best passages (not sent). " \
         "Usage: /recall QUERY  |  /recall --send QUERY (also sends them to the model)"
    def recall(args = [], _unused = nil)
      send_them = args.first == SEND_FLAG
      query     = (send_them ? args.drop(1) : args).join(' ').strip
      return show('Usage: /recall QUERY  |  /recall --send QUERY') if query.empty?
      return nil unless DocumentIndex.ready?

      recalled(query, DocumentIndex.recall(query), send_them)
    end

    private

    # Show the matches; return the passages for the model when asked to.
    def recalled(query, hits, send_them)
      return show(DocumentReport.listing({})) if DocumentIndex.sources.empty?
      return show(DocumentReport.matches(query, hits)) unless send_them && hits.any?

      DocumentReport.context(query, hits)
    end

    # Print +text+ on stdout; nothing for the model.
    def show(text)
      puts text
      nil
    end
  end
end
