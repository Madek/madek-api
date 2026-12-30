require "spec_helper"

# An account can be deactivated (users.active_until). A deactivated person has
# no access: not with an API token and not with a session that still runs.
describe "access of a deactivated account" do
  def auth_info_status(headers = {})
    connection = Faraday.new(url: api_base_url,
                             headers: { accept: "application/json" }.merge(headers)) do |conn|
      yield(conn) if block_given?
      conn.response :json, content_type: /\bjson$/
      conn.adapter Faraday.default_adapter
    end
    connection.get("/api/auth-info").status
  end

  let(:user) { FactoryBot.create :user }

  def deactivate!
    user.update!(active_until: 1.day.ago)
  end

  context "with an API token" do
    let(:token) { ApiToken.create! user: user, scope_read: true, scope_write: true }

    it "as user name of basic auth: ends with the deactivation" do
      expect(auth_info_status { |conn| conn.basic_auth(token.token, nil) }).to be == 200
      deactivate!
      expect(auth_info_status { |conn| conn.basic_auth(token.token, nil) }).to be == 401
    end

    it "as password of basic auth: ends with the deactivation" do
      expect(auth_info_status { |conn| conn.basic_auth("anything", token.token) }).to be == 200
      deactivate!
      expect(auth_info_status { |conn| conn.basic_auth("anything", token.token) }).to be == 401
    end

    it "in the authorization header: ends with the deactivation" do
      expect(auth_info_status("Authorization" => "token #{token.token}")).to be == 200
      deactivate!
      expect(auth_info_status("Authorization" => "token #{token.token}")).to be == 401
    end

    it "stays for an account that is active until a time to come" do
      user.update!(active_until: 1.day.from_now)
      expect(auth_info_status("Authorization" => "token #{token.token}")).to be == 200
    end
  end

  context "with a session" do
    let(:session) do
      UserSession.create!(
        user: user,
        auth_system: AuthSystem.find_by!(id: "password"),
        meta_data: { http_user_agent: "API Test", remote_addr: "127.0.0.1" },
      )
    end

    def cookie
      { "Cookie" => "#{Madek::Constants::MADEK_SESSION_COOKIE_NAME}=#{session.token}" }
    end

    it "ends with the deactivation" do
      expect(auth_info_status(cookie)).to be == 200
      deactivate!
      expect(auth_info_status(cookie)).to be == 401
    end
  end
end
