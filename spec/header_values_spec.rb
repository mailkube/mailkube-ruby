# frozen_string_literal: true

# A caller value the SDK sends as an HTTP header (the API key, the User-Agent suffix, an
# idempotency key) must never reach the wire when it could split the request or when the HTTP
# library cannot encode it. The suffix is dropped; every other value raises the base error before
# any request, naming the parameter and never the value.
RSpec.describe "header values supplied by the caller" do
  # One value per class of failure: a Latin-1 letter, the last Latin-1 code point, an astral
  # character, a bare CR, a bare LF, a CRLF pair, an invalid UTF-8 byte and a binary string.
  unsendable = {
    "a Latin-1 letter" => "café",
    "the last Latin-1 code point" => "xÿ",
    "an emoji" => "x\u{1F600}",
    "a carriage return" => "x\ry",
    "a line feed" => "x\ny",
    "a CRLF pair" => "x\r\ny",
    "an invalid UTF-8 byte" => "x\xC3",
    "a binary string with a high byte" => "x\xC3".b
  }.freeze
  sdk_token = "mailkube-ruby/#{Mailkube::VERSION}"
  refusal = ->(name) { "#{name} contains a non-ASCII character or a line break, so it cannot be sent as a header." }

  around do |example|
    saved = ENV.fetch("MAILKUBE_API_KEY", nil)
    ENV.delete("MAILKUBE_API_KEY")
    example.run
  ensure
    saved.nil? ? ENV.delete("MAILKUBE_API_KEY") : ENV["MAILKUBE_API_KEY"] = saved
  end

  describe "the User-Agent suffix" do
    unsendable.each do |label, value|
      it "is ignored when it holds #{label}, leaving the SDK token alone" do
        client, adapter = client_with_user_agent_suffix("cli/#{value}")
        client.emails.send(**minimal_send)

        expect(adapter.calls.first[:headers]["User-Agent"]).to eq(sdk_token)
      end
    end

    it "trims a trailing line break, as every SDK trims surrounding whitespace" do
      client, adapter = client_with_user_agent_suffix("my-cli/1.0.0\n")
      client.emails.send(**minimal_send)

      expect(adapter.calls.first[:headers]["User-Agent"]).to eq("#{sdk_token} my-cli/1.0.0")
    end

    it "is ignored when a line break sits inside the value" do
      client, adapter = client_with_user_agent_suffix("my-cli/1.0.0\nX-Injected: 1")
      client.emails.send(**minimal_send)

      expect(adapter.calls.first[:headers]["User-Agent"]).to eq(sdk_token)
    end

    it "never meets a binary API key in an encoding error, whatever the suffix holds" do
      adapter = SpecHelpers::StubAdapter.new

      expect { Mailkube::Client.new(api_key: "mk_x\xC3".b, http: adapter, user_agent_suffix: "cli/é") }
        .to raise_error(an_instance_of(Mailkube::Error))
    end
  end

  describe "the API key" do
    unsendable.each do |label, value|
      key = "mk_#{value}"

      it "raises the base error at construction when the argument holds #{label}" do
        expect { Mailkube::Client.new(api_key: key, http: SpecHelpers::StubAdapter.new) }
          .to raise_error(an_instance_of(Mailkube::Error), refusal.call("api_key"))
      end

      it "raises the base error at construction when the environment variable holds #{label}" do
        ENV["MAILKUBE_API_KEY"] = key

        expect { Mailkube::Client.new(http: SpecHelpers::StubAdapter.new) }
          .to raise_error(an_instance_of(Mailkube::Error), refusal.call("MAILKUBE_API_KEY"))
      end
    end

    it "still accepts a plain key" do
      expect { Mailkube::Client.new(api_key: "mk_live_abc-123", http: SpecHelpers::StubAdapter.new) }
        .not_to raise_error
    end
  end

  describe "the idempotency key" do
    unsendable.each do |label, value|
      it "raises the base error before any request when it holds #{label}" do
        client, adapter = client_with

        expect { client.emails.send(**minimal_send, idempotency_key: "k#{value}") }
          .to raise_error(an_instance_of(Mailkube::Error), refusal.call("idempotency_key"))
        expect(adapter.calls).to be_empty
      end
    end

    it "never puts the value in the message" do
      client, = client_with

      expect { client.emails.send(**minimal_send, idempotency_key: "secret-é-value") }
        .to raise_error(Mailkube::Error) { |error| expect(error.message).not_to include("secret") }
    end

    it "still sends a plain key" do
      client, adapter = client_with
      client.emails.send(**minimal_send, idempotency_key: "order-1234_shipped:v2")

      expect(adapter.calls.first[:headers]).to include("Idempotency-Key" => "order-1234_shipped:v2")
    end
  end
end
