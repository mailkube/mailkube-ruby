# frozen_string_literal: true

module Mailkube
  # The one test a caller-supplied value passes before it becomes an HTTP header.
  #
  # @api private This is internal plumbing, not part of the supported surface.
  #
  # The API key, the User-Agent suffix and the idempotency key travel as header values. A value
  # holding CR or LF could split the request, and one holding a non-ASCII character is either
  # refused by `Net::HTTP`, sent as bytes the server never issued, or, next to a value of another
  # encoding, raised as an `Encoding::CompatibilityError` that is no part of this gem's hierarchy.
  # So a value is **sendable** only when it is ASCII and holds no line break, and the same
  # predicate answers for every such value rather than each call site growing its own.
  module HeaderValue
    # Whether a value can go out as a header exactly as given.
    #
    # `ascii_only?` runs first and short-circuits, because matching a regexp against a string with
    # an invalid byte sequence raises; a string that fails the first test never reaches the second.
    #
    # @param value [String] the caller's value.
    # @return [Boolean] true when the value is ASCII only and contains no CR or LF.
    def self.sendable?(value) = value.ascii_only? && !value.match?(/[\r\n]/)

    # Return the value, or raise the base error naming the parameter.
    #
    # The message names the parameter and never the value, which may be a secret.
    #
    # @param name [String] the parameter, or the environment variable the value came from.
    # @param value [String] the caller's value.
    # @return [String] the same value, when it is sendable.
    # @raise [Error] when the value contains a non-ASCII character, CR or LF.
    def self.check!(name, value)
      return value if sendable?(value)

      raise Error, "#{name} contains a non-ASCII character or a line break, so it cannot be sent as a header."
    end
  end
end
