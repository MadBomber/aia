# frozen_string_literal: true

source "https://rubygems.org"

# gem 'ractor_queue  # dependency of robot_lab

group :development do
  gem 'aigcm'
  gem 'debug_me'
  gem 'deep-cover', require: false
  gem 'fasterer'
  gem 'flay'
  gem 'flog'
  gem 'reek'
  gem 'rubocop'
  gem 'simplecov_lcov_formatter'

  # Not an aia dependency: users bring it with --require shared_tools.
  # Listed here so bin/aia (which runs under bundler/setup) can load it
  # and its dependencies (csv, nokogiri) for examples 18 and 30.
  gem 'dentaku' # shared_tools CalculatorTool (an optional shared_tools dependency)
  gem 'shared_tools', '>= 0.7.1'

  # Not an aia dependency: users install it to run Claude Code as a model.
  # The network/robot tests use claude_code/sonnet-5.5 because the provider
  # accepts any model id without registry lookup or API keys in ENV.
  gem 'ruby_llm', '~> 2.2.3'
  gem 'ruby_llm-providers-claude_code'

  # Not aia dependencies: optional robot_lab extensions aia uses when a
  # setting asks for one (audit.db, /index and /recall, skills.mode auto,
  # sandbox.enabled). Users install the ones they want. Listed here so the
  # tests run against the released gems. robot_lab-durable is left out: its
  # htm dependency needs PostgreSQL and conflicts with this bundle's json.
  gem 'robot_lab-audit', '~> 0.6'
  gem 'robot_lab-document_store', '~> 0.6'
  gem 'robot_lab-sandbox', '~> 0.6'

  # robot_lab-document_store needs fastembed, which needs tokenizers. The
  # released tokenizers (0.7.0) does not build on Ruby 4.1; upstream master
  # does. Drop this once a tokenizers release supports Ruby 4.1.
  if Gem::Version.new(RUBY_VERSION) >= Gem::Version.new('4.1')
    gem 'tokenizers', github: 'MadBomber/robot_lab-tokenizer', branch: 'ruby-4.1'
  end
end

gemspec
