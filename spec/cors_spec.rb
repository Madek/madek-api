require "spec_helper"

# Pages of other origins may read the answers of the API when CORS is enabled
# (setting services.api.cors_enabled; it is on for the service under test, see
# cider-ci/templates/settings.yml). They read what everybody may read. They
# never get what the session of a person allows: the API does not send the
# header Access-Control-Allow-Credentials, and without it a browser keeps the
# answer to a request with a session cookie from the page.
describe "CORS" do
  let(:origin) { "https://other-origin.example" }

  def connection(headers = {})
    Faraday.new(url: api_base_url,
                headers: { accept: "application/json", "Origin" => origin }.merge(headers)) do |conn|
      conn.response :json, content_type: /\bjson$/
      conn.adapter Faraday.default_adapter
    end
  end

  let(:user) { FactoryBot.create :user }
  let(:session) do
    UserSession.create!(
      user: user,
      auth_system: AuthSystem.find_by!(id: "password"),
      meta_data: { http_user_agent: "API Test", remote_addr: "127.0.0.1" },
    )
  end
  let(:cookie) do
    { "Cookie" => "#{Madek::Constants::MADEK_SESSION_COOKIE_NAME}=#{session.token}" }
  end

  it "answers name the origin of the request" do
    response = connection.get("/api/media-entries/")
    expect(response.status).to be == 200
    expect(response.headers["access-control-allow-origin"]).to be == origin
  end

  it "answers do not allow credentials" do
    ["/api/", "/api/media-entries/", "/api/collections/", "/api/auth-info"].each do |path|
      response = connection.get(path)
      expect(response.headers["access-control-allow-credentials"]).to be_nil
    end
  end

  it "answers to a request with a session do not allow credentials either" do
    response = connection(cookie).get("/api/auth-info")
    expect(response.status).to be == 200
    expect(response.headers["access-control-allow-credentials"]).to be_nil
    response = connection(cookie).get("/api/media-entries/")
    expect(response.headers["access-control-allow-credentials"]).to be_nil
  end

  it "the answer to a preflight request does not allow credentials" do
    response = connection("Access-Control-Request-Method" => "GET")
      .run_request(:options, "/api/media-entries/", nil, nil)
    expect(response.headers["access-control-allow-credentials"]).to be_nil
  end
end
