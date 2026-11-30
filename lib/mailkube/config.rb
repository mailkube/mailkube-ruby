# frozen_string_literal: true

require "uri"

module Mailkube
  # Resolved client configuration: the key, the origin, the timeout and the default headers.
  #
  # @api private This is internal plumbing, not part of the supported surface. Configure the client
  #   through `Client.new` or the environment; both are documented in the README.
  #
  # This is the only place configuration is read, and the only place a URL is built. Keeping the
  # origin guard here rather than in a resource protects every future link-following feature for
  # free. Instances are frozen: a client that cannot be reconfigured after construction is a
  # client that cannot develop a concurrency bug.
  class Config
    # Environment variable holding the API key.
    ENV_API_KEY = "MAILKUBE_API_KEY"
    # Environment variable overriding the API base URL.
    ENV_BASE_URL = "MAILKUBE_BASE_URL"
    # Per-request timeout in seconds when the caller does not set one.
    DEFAULT_TIMEOUT = 30

    # @return [String] the resolved API base URL, always ending in a slash.
    attr_reader :base_url
    # @return [Integer, Float] the per-request timeout in seconds.
    attr_reader :timeout

    # Resolve configuration from the arguments, then the environment, then the defaults.
    #
    # @param api_key [String, nil] the API key; falls back to `MAILKUBE_API_KEY`.
    # @param base_url [String, nil] the API base URL; falls back to `MAILKUBE_BASE_URL`.
    # @param timeout [Integer, Float] the per-request timeout in seconds.
    # @param user_agent_suffix [String, nil] a `name/version` token identifying software that
    #   wraps this SDK, appended after this SDK's own token. A value containing CR, LF or any
    #   non-ASCII character is ignored.
    # @raise [ConfigurationError] when no API key is available.
    # @raise [Error] when the API key contains a non-ASCII character, CR or LF, so it cannot be sent
    #   as a header. The message names `api_key`, or `MAILKUBE_API_KEY` when the key came from the
    #   environment, and never the key.
    def initialize(api_key: nil, base_url: nil, timeout: DEFAULT_TIMEOUT, user_agent_suffix: nil)
      @api_key = resolve_api_key(api_key)
      @base_url = base_url || ENV.fetch(ENV_BASE_URL, nil) || Mailkube::DEFAULT_BASE_URL
      @timeout = timeout
      @user_agent_suffix = sendable_suffix(user_agent_suffix)
      freeze
    end

    # The auth and non-browser identification headers sent on every request.
    #
    # The User-Agent is required: the API rejects a request without one. It reports
    # Mailkube::VERSION, which the gemspec also reads, so it cannot drift from the released
    # version.
    #
    # @return [Hash{String => String}] the default headers.
    def default_headers
      {
        "Authorization" => "Bearer #{@api_key}",
        "User-Agent" => user_agent,
        "Content-Type" => "application/json",
        "Accept" => "application/json"
      }
    end

    # This gem's token, plus any suffix a wrapping tool supplied.
    #
    # The SDK token always leads, so attribution of the SDK itself never depends on what the
    # wrapper chose to call itself.
    #
    # @return [String] the User-Agent value.
    def user_agent
      agent = "mailkube-ruby/#{VERSION}"
      @user_agent_suffix.empty? ? agent : "#{agent} #{@user_agent_suffix}"
    end

    # Join a relative path onto the base URL, attach the query, and refuse any absolute URL off
    # the base URL's origin.
    #
    # Every request carries the Authorization header, so following a link that names a foreign
    # host would hand that host the API key.
    #
    # The query is attached **after** the origin check and only when there is one, so an absolute
    # page link the API issued keeps its own query untouched and an unfiltered listing produces no
    # `?` at all. `URI.encode_www_form` — not {Serialization.escape_segment} — is correct here: a
    # space in a query value is `+`, and a space in a path segment is `%20`.
    #
    # @param path [String] a relative path, or an absolute URL the API itself issued.
    # @param params [Hash{String => String}] query parameters, already rendered to strings by
    #   {Serialization.query}.
    # @return [String] the absolute URL to request.
    # @raise [ConfigurationError] when the result is not on the configured origin.
    def build_url(path, params = {})
      base = URI.parse(@base_url)
      resolved = base.merge(path)
      unless resolved.scheme == base.scheme && resolved.host == base.host && resolved.port == base.port
        raise ConfigurationError, "refusing to follow #{resolved}: it is not on the configured API origin"
      end

      resolved.query = URI.encode_www_form(params) unless params.empty?
      resolved.to_s
    rescue URI::InvalidURIError, URI::InvalidComponentError => e
      raise ConfigurationError, "invalid URL #{path.inspect}: #{e.message}"
    end

    private

    # The key from the argument, else the environment, checked as a header value.
    #
    # @param argument [String, nil] the `api_key:` argument.
    # @return [String] the key.
    # @raise [ConfigurationError] when no key is available.
    # @raise [Error] when the key cannot be sent as a header.
    def resolve_api_key(argument)
      key = argument || ENV.fetch(ENV_API_KEY, nil)
      raise ConfigurationError, "no API key provided: pass api_key: or set #{ENV_API_KEY}" if key.nil? || key.empty?

      HeaderValue.check!(argument.nil? ? ENV_API_KEY : "api_key", key)
    end

    # The suffix to append, or an empty string when there is none or it cannot be sent.
    #
    # Trimmed first, then tested, as every mailkube SDK does, so surrounding whitespace including
    # a trailing newline is removed rather than refused. A non-ASCII value is dropped before
    # `strip` sees it, because `strip` raises on an invalid UTF-8 byte. A refused suffix is
    # dropped rather than sanitized: a value that could split the request or that the HTTP
    # library cannot encode is not one this gem will send, and repairing it would hide the
    # caller's bug.
    #
    # @param suffix [String, nil] the `user_agent_suffix:` argument.
    # @return [String] the trimmed suffix, or an empty string.
    def sendable_suffix(suffix)
      raw = suffix.to_s
      return "" unless raw.ascii_only?

      trimmed = raw.strip
      HeaderValue.sendable?(trimmed) ? trimmed : ""
    end
  end
end
