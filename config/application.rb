require_relative "boot"

require "rails/all"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module Checkjjaek4
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.1

    # Please, add to the `ignore` list any other `lib` subdirectories that do
    # not contain `.rb` files, or that should not be reloaded or eager loaded.
    # Common ones are `templates`, `generators`, or `middleware`, for example.
    config.autoload_lib(ignore: %w[assets tasks])

    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.
    #
    # config.time_zone = "Central Time (US & Canada)"
    config.time_zone = "Asia/Seoul"
    # config.eager_load_paths << Rails.root.join("extras")

    config.i18n.default_locale = :ko
    config.i18n.available_locales = %i[ko en]
    config.i18n.fallbacks = [ :en ]
    config.active_model.i18n_customize_full_message = true
    # Photos cannot be reached through bearer signed IDs or Disk URLs.
    config.active_storage.draw_routes = false

    # Active Record Encryption uses credentials by default. Deployment can supply
    # the same persistent keys through environment variables.
    %i[primary_key deterministic_key key_derivation_salt].each do |key|
      value = ENV["ACTIVE_RECORD_ENCRYPTION_#{key.upcase}"]
      config.active_record.encryption.public_send("#{key}=", value) if value.present?
    end
  end
end
