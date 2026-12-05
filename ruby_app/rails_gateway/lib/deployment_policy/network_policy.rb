require "ipaddr"

module DeploymentPolicy
  # Which `Host` headers the gateway answers and whether it sits behind TLS.
  #
  # Production serves on the Hugging Face Space, where the platform terminates TLS and
  # sets SPACE_HOST. A local `docker run` has neither, so it stays plain HTTP and
  # answers loopback names only. Self-hosted deployments opt in through the
  # environment:
  #
  #   RAILS_ALLOWED_HOSTS  comma-separated names; ".example.com" also admits subdomains
  #   RAILS_FORCE_SSL      1/0 overrides the SPACE_HOST default for assume_ssl + force_ssl
  class NetworkPolicy
    # Probes by the platform and the image health check carry whatever Host they like.
    HEALTH_PATHS = %w[/up /api/health /health].freeze
    LOOPBACK_HOSTS = [ "localhost", IPAddr.new("127.0.0.0/8"), IPAddr.new("::1") ].freeze
    ENABLED = %w[1 true yes on].freeze
    DISABLED = %w[0 false no off].freeze

    def initialize(environment = ENV)
      @environment = environment
    end

    # Host entries for `config.hosts`; never empty, so DNS rebinding protection is always on.
    def hosts
      LOOPBACK_HOSTS + configured_names
    end

    def tls?
      value = @environment["RAILS_FORCE_SSL"].to_s.strip.downcase
      return ENABLED.include?(value) if ENABLED.include?(value) || DISABLED.include?(value)

      space_host.present?
    end

    def health_path?(request)
      HEALTH_PATHS.include?(request.path)
    end

    private

    def configured_names
      names = @environment["RAILS_ALLOWED_HOSTS"].to_s.split(",")
      names << space_host
      names.map { |name| name.to_s.strip.downcase }.reject(&:empty?).uniq
    end

    def space_host
      @environment["SPACE_HOST"].to_s.strip.downcase.presence
    end
  end
end
