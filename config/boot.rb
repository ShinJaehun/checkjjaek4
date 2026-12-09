ENV["BUNDLE_GEMFILE"] ||= File.expand_path("../Gemfile", __dir__)

# Allow Rails to fall back to credentials when no explicit signing key is provided.
ENV.delete("SECRET_KEY_BASE") if ENV["SECRET_KEY_BASE"] == ""

require "bundler/setup" # Set up gems listed in the Gemfile.
require "bootsnap/setup" # Speed up boot time by caching expensive operations.
