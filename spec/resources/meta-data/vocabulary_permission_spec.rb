require "spec_helper"

# A meta datum belongs to a vocabulary, and a vocabulary can be closed to the
# public. The list of the meta data of a media entry leaves the meta data of
# such a vocabulary out for callers who may not view it. The addresses of a
# single meta datum follow the same rule, and so do the links between a meta
# datum and its people.
describe "meta data of a vocabulary that is not public" do
  def client_for(entity = nil)
    Faraday.new(url: api_base_url, headers: { accept: "application/json" }) do |conn|
      conn.basic_auth(*basic_auth_credentials_for(entity)) if entity
      conn.response :json, content_type: /\bjson$/
      conn.adapter Faraday.default_adapter
    end
  end

  def status(entity, path)
    client_for(entity).get(path).status
  end

  let!(:open_vocabulary) do
    FactoryBot.create :vocabulary, id: "open", enabled_for_public_view: true
  end
  let!(:closed_vocabulary) do
    FactoryBot.create :vocabulary, id: "closed", enabled_for_public_view: false
  end
  let(:open_key) { FactoryBot.create :meta_key_text, id: "open:note" }
  let(:closed_key) { FactoryBot.create :meta_key_text, id: "closed:note" }

  let(:keeper) { FactoryBot.create :user }
  let(:somebody) { FactoryBot.create :user }
  let(:reader) do
    FactoryBot.create(:user).tap do |user|
      FactoryBot.create :vocabulary_user_permission,
        vocabulary: closed_vocabulary, user: user, view: true, use: false
    end
  end
  let(:reader_by_group) do
    FactoryBot.create(:user).tap do |user|
      group = FactoryBot.create :group
      group.users << user
      FactoryBot.create :vocabulary_group_permission,
        vocabulary: closed_vocabulary, group: group, view: true, use: false
    end
  end

  let(:entry) do
    FactoryBot.create :media_entry, responsible_user: keeper,
                                    is_published: true, get_metadata_and_previews: true
  end
  let!(:open_datum) do
    FactoryBot.create :meta_datum_text, media_entry: entry, meta_key: open_key,
                                        string: "for everybody"
  end
  let!(:closed_datum) do
    FactoryBot.create :meta_datum_text, media_entry: entry, meta_key: closed_key,
                                        string: "not for everybody"
  end

  it "the list of the entry's meta data leaves it out" do
    response = client_for(nil).get("/api/media-entries/#{entry.id}/meta-data/")
    expect(response.status).to be == 200
    ids = response.body["meta-data"].map { |md| md["id"] }
    expect(ids).to include open_datum.id
    expect(ids).not_to include closed_datum.id
  end

  describe "the single meta datum" do
    it "of a public vocabulary is answered to everybody" do
      response = client_for(nil).get("/api/meta-data/#{open_datum.id}")
      expect(response.status).to be == 200
      expect(response.body["value"]).to be == "for everybody"
      expect(status(nil, "/api/meta-data/#{open_datum.id}/data-stream")).to be == 200
    end

    it "is not answered without sign-in" do
      response = client_for(nil).get("/api/meta-data/#{closed_datum.id}")
      expect(response.status).to be == 401
      expect(response.body.to_s).not_to include "not for everybody"
      response = client_for(nil).get("/api/meta-data/#{closed_datum.id}/data-stream")
      expect(response.status).to be == 401
      expect(response.body.to_s).not_to include "not for everybody"
    end

    it "is not answered to a person without a permission for the vocabulary" do
      expect(status(somebody, "/api/meta-data/#{closed_datum.id}")).to be == 403
      expect(status(somebody, "/api/meta-data/#{closed_datum.id}/data-stream")).to be == 403
      # also not to the person who is responsible for the entry
      expect(status(keeper, "/api/meta-data/#{closed_datum.id}")).to be == 403
    end

    it "is answered to a person who may view the vocabulary" do
      [reader, reader_by_group].each do |person|
        response = client_for(person).get("/api/meta-data/#{closed_datum.id}")
        expect(response.status).to be == 200
        expect(response.body["value"]).to be == "not for everybody"
        expect(status(person, "/api/meta-data/#{closed_datum.id}/data-stream")).to be == 200
      end
    end

    it "of a set follows the same rule" do
      set = FactoryBot.create :collection, responsible_user: keeper, get_metadata_and_previews: true
      datum = FactoryBot.create :meta_datum_text, collection: set, media_entry: nil,
                                                  meta_key: closed_key, string: "not for everybody"
      expect(status(nil, "/api/meta-data/#{datum.id}")).to be == 401
      expect(status(somebody, "/api/meta-data/#{datum.id}")).to be == 403
      expect(status(reader, "/api/meta-data/#{datum.id}")).to be == 200
    end
  end

  describe "the address of a meta datum by its key" do
    def path(key)
      "/api/media-entries/#{entry.id}/meta-data/#{key.id}/data-stream"
    end

    it "leads to the meta datum of a public vocabulary" do
      response = client_for(nil).get(path(open_key))
      expect(response.status).to be_between(301, 303)
      expect(response.headers["location"]).to include open_datum.id
    end

    it "leads nowhere for a caller who may not view the vocabulary" do
      [nil, somebody].each do |caller|
        response = client_for(caller).get(path(closed_key))
        expect(response.status).to be == 404
        expect(response.headers["location"].to_s).not_to include closed_datum.id
      end
    end

    it "leads to the meta datum for a person who may view the vocabulary" do
      response = client_for(reader).get(path(closed_key))
      expect(response.status).to be_between(301, 303)
      expect(response.headers["location"]).to include closed_datum.id
    end
  end

  describe "the link between a meta datum and a person" do
    let(:open_people_key) { FactoryBot.create :meta_key_people, id: "open:people" }
    let(:closed_people_key) { FactoryBot.create :meta_key_people, id: "closed:people" }

    def link_of(datum)
      MetaDatum::Person.where(meta_datum_id: datum.id).first
    end

    it "is answered for a public entry and a public vocabulary" do
      datum = FactoryBot.create :meta_datum_people, media_entry: entry, meta_key: open_people_key
      response = client_for(nil).get("/api/meta-data-people/#{link_of(datum).id}")
      expect(response.status).to be == 200
      expect(response.body["meta_datum_id"]).to be == datum.id
    end

    it "follows the vocabulary of its meta datum" do
      datum = FactoryBot.create :meta_datum_people, media_entry: entry, meta_key: closed_people_key
      path = "/api/meta-data-people/#{link_of(datum).id}"
      expect(status(nil, path)).to be == 401
      expect(status(somebody, path)).to be == 403
      expect(status(reader, path)).to be == 200
    end

    it "follows the media entry of its meta datum" do
      hidden_entry = FactoryBot.create :media_entry, responsible_user: keeper,
                                                     is_published: true, get_metadata_and_previews: false
      datum = FactoryBot.create :meta_datum_people, media_entry: hidden_entry, meta_key: open_people_key
      path = "/api/meta-data-people/#{link_of(datum).id}"
      expect(status(nil, path)).to be == 401
      expect(status(somebody, path)).to be == 403
      expect(status(keeper, path)).to be == 200
    end

    it "answers 404 for a link that does not exist" do
      expect(status(nil, "/api/meta-data-people/#{SecureRandom.uuid}")).to be == 404
    end
  end
end
