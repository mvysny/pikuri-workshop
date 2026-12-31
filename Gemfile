# frozen_string_literal: true

source 'https://rubygems.org'

# The workshop gems, each in its own subdirectory with its own gemspec.
gemspec path: 'pikuri-extractors'
gemspec path: 'pikuri-vectordb'
gemspec path: 'pikuri-rag'
gemspec path: 'pikuri-skills'
gemspec path: 'pikuri-tasks'
gemspec path: 'pikuri-memory'
gemspec path: 'pikuri-mcp'
gemspec path: 'pikuri-lsp'
gemspec path: 'pikuri-code'
gemspec path: 'pikuri-os'
gemspec path: 'pikuri-conversations'
gemspec path: 'pikuri-stemmers'

# pikuri itself, "just" a dependency, its released gems from rubygems: the
# gemspecs take pikuri-core, -workspace and -fileindex at
# Pikuri::Workshop::PIKURI, and Gemfile.lock names the one release this was
# built against. The gems no workshop gemspec names are the demo binaries'
# and the specs' choices, at the same constraint: the `agent` tool for
# pikuri-code, pikuri-os and pikuri-computer, web tools, the PDF extractor
# for pikuri-corpus and vectordb's line-range spec, and Thunderbird for
# pikuri-computer.
#
# FOR NOW, pikuri's master at one pushed commit: HistoryFile saves a
# message's `extra`, which no pikuri release has yet. Back to rubygems, the
# lines below the block, once pikuri releases it (AGENTS.md: "pikuri comes
# from rubygems, never from git"). Move it by editing PIKURI_REF to a pushed
# commit, then `bundle install`.
require_relative 'version'
PIKURI_REF = 'f444a5077431747fd493ba17a5a4f04c95173e76'
git 'https://github.com/mvysny/pikuri.git', ref: PIKURI_REF do
  gem 'pikuri-core'
  gem 'pikuri-fileindex'
  gem 'pikuri-html'
  gem 'pikuri-pdf'
  gem 'pikuri-subagents'
  gem 'pikuri-thunderbird'
  gem 'pikuri-web'
  gem 'pikuri-workspace'
end
# What pikuri-thunderbird stands on, at the commit PIKURI_REF's own
# Gemfile.lock names, until its first release; move the two together.
gem 'thunderbird_desktop', git: 'https://github.com/mvysny/thunderbird_desktop.git',
                           ref: '841d66e8d8f6c4ca6b41ad77d0c79f971bbdd9b0'
# gem 'pikuri-pdf',         Pikuri::Workshop::PIKURI
# gem 'pikuri-subagents',   Pikuri::Workshop::PIKURI
# gem 'pikuri-thunderbird', Pikuri::Workshop::PIKURI
# gem 'pikuri-web',         Pikuri::Workshop::PIKURI

group :test do
  # Test runner. We use the rspec-core describe/it harness but write
  # assertions in minitest style — see AGENTS.md.
  gem 'rspec-core', '~> 3.13'

  # Provides the minitest-style assertion methods (assert_equal, refute,
  # …) used throughout spec/.
  gem 'minitest', '~> 6.0'

  # Finnish morphology (FFI to the distro's libvoikko) for pikuri-stemmers'
  # specs: real Voikko::Analysis values, and the real dictionary where
  # libvoikko1 + voikko-fi are installed. 0.2 brings Analysis#morphemes and
  # Voikko#language.
  gem 'voikko', '~> 0.2'
end

group :development do
  # Generates YARD docs from the inline tags required by AGENTS.md.
  gem 'yard', '~> 0.9.43'

  # Drives the Rakefile (lockstep release task + fan-out test task).
  gem 'rake', '~> 13.0'
end
