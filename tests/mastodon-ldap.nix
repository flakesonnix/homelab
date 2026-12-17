{ pkgs, self }:
let
  mastodon = self.nixosConfigurations.mireo.config.services.mastodon.package;
in
pkgs.runCommand "mastodon-ldap-only"
  {
    nativeBuildInputs = [
      pkgs.ruby
      pkgs.python3
    ];
  }
  ''
    ruby - "${mastodon}/lib/devise/strategies/two_factor_ldap_authenticatable.rb" <<'RUBY'
    # Exercise the shipped strategy without starting Rails or using real secrets.
    module Devise
      module Strategies
        def self.add(*); end
        class Base
          attr_reader :result
          def params = { user: { password: "fixture-password" } }
          def scope = :user
          def mapping = Struct.new(:to).new(FixtureDirectory)
          def success!(user) = @result = [:success, user]
          def fail!(_) = @result = [:terminal_failure]
        end
      end
    end
    module Warden
      module Strategies
        def self.add(*); end
      end
    end
    class FixtureDirectory
      class << self
        attr_accessor :user
        def authenticate_with_ldap(_) = user
      end
    end
    $LOADED_FEATURES.concat(["net/ldap.rb", "devise/strategies/base.rb"])
    load ARGV.fetch(0)
    user = Object.new
    def user.otp_required_for_login? = raise("LDAP-only must not require a second factor")
    FixtureDirectory.user = user
    strategy = Devise::Strategies::TwoFactorLdapAuthenticatable.new
    strategy.authenticate!
    raise "LDAP success rejected" unless strategy.result == [:success, user]
    FixtureDirectory.user = nil
    strategy.authenticate!
    raise "local fallback was not stopped" unless strategy.result == [:terminal_failure]
    RUBY
    python3 - "${mastodon}" <<'PY'
    from pathlib import Path
    import sys
    root = Path(sys.argv[1])
    sessions = (root / "app/controllers/auth/sessions_controller.rb").read_text()
    assert "include Auth::TwoFactorAuthenticationConcern" not in sessions
    assert "include Auth::SignInTokenAuthenticationConcern" not in sessions
    assert "return user if Devise.ldap_authentication" in sessions
    devise = (root / "config/initializers/devise.rb").read_text()
    assert "manager.default_strategies(scope: :user).replace([:two_factor_ldap_authenticatable])" in devise
    print("LDAP strategy, terminal failure and removal of alternate login flows passed")
    PY
    touch "$out"
  ''
