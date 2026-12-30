require "spec_helper"

# A list answers with what the caller may view: what is public and, for a
# signed-in caller, what they are responsible for or what is entrusted to them.
# It is the rule that also decides about a single media entry or set.
describe "what the lists show to a caller" do
  def client_for(entity = nil)
    Faraday.new(url: api_base_url, headers: { accept: "application/json" }) do |conn|
      conn.basic_auth(*basic_auth_credentials_for(entity)) if entity
      conn.response :json, content_type: /\bjson$/
      conn.adapter Faraday.default_adapter
    end
  end

  def listed(entity, path, key, params = {})
    response = client_for(entity).get(path, params)
    expect(response.status).to be == 200
    response.body[key]
  end

  def entry_ids(entity = nil, params = {})
    listed(entity, "/api/media-entries/", "media-entries", params).map { |e| e["id"] }
  end

  def set_ids(entity = nil, params = {})
    listed(entity, "/api/collections/", "collections", params).map { |c| c["id"] }
  end

  def arc_pairs(entity = nil, params = {})
    listed(entity, "/api/collection-media-entry-arcs/", "collection-media-entry-arcs", params)
      .map { |a| [a["collection_id"], a["media_entry_id"]] }
  end

  # people
  let(:keeper) { FactoryBot.create :user }
  let(:owner) { FactoryBot.create :user }
  let(:entrusted_user) { FactoryBot.create :user }
  let(:group_member) { FactoryBot.create :user }
  let(:delegate) { FactoryBot.create :user }
  let(:delegate_by_group) { FactoryBot.create :user }
  let(:somebody) { FactoryBot.create :user }
  let(:api_client) { FactoryBot.create :api_client, password: "TOPSECRET" }
  let(:other_api_client) { FactoryBot.create :api_client, password: "TOPSECRET" }

  let(:group) do
    group = FactoryBot.create :group
    group.users << group_member
    group
  end

  let(:delegation) do
    delegation = FactoryBot.create :delegation
    delegation.users << delegate
    group_of_delegation = FactoryBot.create :group
    group_of_delegation.users << delegate_by_group
    delegation.groups << group_of_delegation
    delegation
  end

  def entry(attrs = {})
    FactoryBot.create :media_entry,
                      { responsible_user: keeper, is_published: true,
                        get_metadata_and_previews: false, get_full_size: false }.merge(attrs)
  end

  def set(attrs = {})
    FactoryBot.create :collection,
      { responsible_user: keeper, get_metadata_and_previews: false }.merge(attrs)
  end

  # media entries
  let!(:public_entry) { entry(get_metadata_and_previews: true) }
  let!(:own_entry) { entry(responsible_user: owner) }
  let!(:entrusted_entry) do
    entry.tap do |e|
      FactoryBot.create :media_entry_user_permission,
        media_entry: e, user: entrusted_user, get_metadata_and_previews: true
    end
  end
  let!(:group_entry) do
    entry.tap do |e|
      FactoryBot.create :media_entry_group_permission,
        media_entry: e, group: group, get_metadata_and_previews: true
    end
  end
  let!(:delegation_entry) { entry(responsible_user: nil, responsible_delegation: delegation) }
  let!(:api_client_entry) do
    entry.tap do |e|
      FactoryBot.create :media_entry_api_client_permission,
        media_entry: e, api_client: api_client, get_metadata_and_previews: true
    end
  end

  # sets
  let!(:public_set) { set(get_metadata_and_previews: true) }
  let!(:own_set) { set(responsible_user: owner) }
  let!(:entrusted_set) do
    set.tap do |c|
      FactoryBot.create :collection_user_permission,
        collection: c, user: entrusted_user, get_metadata_and_previews: true
    end
  end
  let!(:group_set) do
    set.tap do |c|
      FactoryBot.create :collection_group_permission,
        collection: c, group: group, get_metadata_and_previews: true
    end
  end
  let!(:delegation_set) { set(responsible_user: nil, responsible_delegation: delegation) }
  let!(:api_client_set) do
    set.tap do |c|
      FactoryBot.create :collection_api_client_permission,
        collection: c, api_client: api_client, get_metadata_and_previews: true
    end
  end
  let!(:hidden_set) { set }

  describe "the list of media entries" do
    it "shows the public ones without sign-in" do
      expect(entry_ids).to match_array [public_entry.id]
    end

    it "shows a person what they are responsible for" do
      expect(entry_ids(owner)).to match_array [public_entry.id, own_entry.id]
    end

    it "shows a person what is entrusted to them" do
      expect(entry_ids(entrusted_user)).to match_array [public_entry.id, entrusted_entry.id]
    end

    it "shows a person what is entrusted to a group of theirs" do
      expect(entry_ids(group_member)).to match_array [public_entry.id, group_entry.id]
    end

    it "shows the members of a delegation what the delegation is responsible for" do
      expect(entry_ids(delegate)).to match_array [public_entry.id, delegation_entry.id]
      expect(entry_ids(delegate_by_group)).to match_array [public_entry.id, delegation_entry.id]
    end

    it "shows a person without any relation the public ones only" do
      expect(entry_ids(somebody)).to match_array [public_entry.id]
    end

    it "shows an API client what is entrusted to it" do
      expect(entry_ids(api_client)).to match_array [public_entry.id, api_client_entry.id]
      expect(entry_ids(other_api_client)).to match_array [public_entry.id]
    end

    it "applies the filters of a request to what the caller may view" do
      expect(entry_ids(nil, "public_get_metadata_and_previews" => "false")).to be == []
      expect(entry_ids(owner, "public_get_metadata_and_previews" => "false")).to match_array [own_entry.id]
      expect(entry_ids(nil, "public_get_metadata_and_previews" => "true")).to match_array [public_entry.id]
      filter = { permissions: [{ key: "responsible_user", value: keeper.id }] }.to_json
      expect(entry_ids(nil, "filter_by" => filter)).to match_array [public_entry.id]
      expect(entry_ids(entrusted_user, "filter_by" => filter)).to match_array [public_entry.id, entrusted_entry.id]
    end
  end

  describe "the list of sets" do
    it "shows the public ones without sign-in" do
      expect(set_ids).to match_array [public_set.id]
    end

    it "shows a person what they are responsible for or what is entrusted to them" do
      expect(set_ids(owner)).to match_array [public_set.id, own_set.id]
      expect(set_ids(entrusted_user)).to match_array [public_set.id, entrusted_set.id]
      expect(set_ids(group_member)).to match_array [public_set.id, group_set.id]
      expect(set_ids(delegate)).to match_array [public_set.id, delegation_set.id]
      expect(set_ids(delegate_by_group)).to match_array [public_set.id, delegation_set.id]
      expect(set_ids(somebody)).to match_array [public_set.id]
    end

    it "shows an API client what is entrusted to it" do
      expect(set_ids(api_client)).to match_array [public_set.id, api_client_set.id]
      expect(set_ids(other_api_client)).to match_array [public_set.id]
    end

    it "shows the sets inside a set only if the caller may view that set" do
      [public_set, hidden_set].each do |parent|
        [public_set, own_set].each do |child|
          next if parent == child
          FactoryBot.create :collection_collection_arc, parent: parent, child: child
        end
      end
      expect(set_ids(nil, "collection_id" => hidden_set.id)).to be == []
      expect(set_ids(owner, "collection_id" => hidden_set.id)).to be == []
      expect(set_ids(keeper, "collection_id" => hidden_set.id)).to match_array [public_set.id]
      expect(set_ids(nil, "collection_id" => public_set.id)).to be == []
      expect(set_ids(owner, "collection_id" => public_set.id)).to match_array [own_set.id]
    end

    it "shows no sets inside a deleted set" do
      deleted_parent = set(get_metadata_and_previews: true, deleted_at: 1.day.ago)
      FactoryBot.create :collection_collection_arc, parent: deleted_parent, child: public_set
      expect(set_ids(nil, "collection_id" => deleted_parent.id)).to be == []
      expect(set_ids(keeper, "collection_id" => deleted_parent.id)).to be == []
    end
  end

  describe "media entries and their sets" do
    before :each do
      [public_set, hidden_set].each do |c|
        [public_entry, own_entry].each do |e|
          FactoryBot.create :collection_media_entry_arc, collection: c, media_entry: e
        end
      end
    end

    it "the list of media entries of a set needs a set that the caller may view" do
      expect(entry_ids(nil, "collection_id" => hidden_set.id)).to be == []
      expect(entry_ids(owner, "collection_id" => hidden_set.id)).to be == []
      expect(entry_ids(keeper, "collection_id" => hidden_set.id)).to match_array [public_entry.id]
      expect(entry_ids(nil, "collection_id" => public_set.id)).to match_array [public_entry.id]
      expect(entry_ids(owner, "collection_id" => public_set.id)).to match_array [public_entry.id, own_entry.id]
    end

    it "it names no relation of a set that the caller may not view" do
      body = client_for(nil).get("/api/media-entries/", "collection_id" => hidden_set.id).body
      expect(body["arcs"].to_a).to be == []
    end

    it "the list of relations shows those between a set and an entry that the caller may view" do
      expect(arc_pairs).to match_array [[public_set.id, public_entry.id]]
      expect(arc_pairs(owner)).to match_array [[public_set.id, public_entry.id],
                                               [public_set.id, own_entry.id]]
      expect(arc_pairs(keeper)).to match_array [[public_set.id, public_entry.id],
                                                [hidden_set.id, public_entry.id]]
      expect(arc_pairs(nil, "collection_id" => hidden_set.id)).to be == []
      expect(arc_pairs(nil, "media_entry_id" => own_entry.id)).to be == []
      expect(arc_pairs(nil, "media_entry_id" => public_entry.id)).to match_array [[public_set.id, public_entry.id]]
    end

    it "a single relation is found only by a caller who may view both ends" do
      visible = Arcs::CollectionMediaEntryArc.find_by(collection: public_set, media_entry: public_entry)
      hidden = Arcs::CollectionMediaEntryArc.find_by(collection: hidden_set, media_entry: public_entry)
      path = "/api/collection-media-entry-arcs/"
      expect(client_for(nil).get(path + visible.id).status).to be == 200
      expect(client_for(nil).get(path + hidden.id).status).to be == 404
      expect(client_for(owner).get(path + hidden.id).status).to be == 404
      expect(client_for(keeper).get(path + hidden.id).status).to be == 200
    end

    it "a deleted set or media entry takes its relations along" do
      deleted_set = set(get_metadata_and_previews: true, deleted_at: 1.day.ago)
      deleted_entry = entry(get_metadata_and_previews: true, deleted_at: 1.day.ago)
      FactoryBot.create :collection_media_entry_arc, collection: deleted_set, media_entry: public_entry
      arc_of_deleted_entry = FactoryBot.create :collection_media_entry_arc,
                                               collection: public_set, media_entry: deleted_entry
      expect(arc_pairs).to match_array [[public_set.id, public_entry.id]]
      expect(arc_pairs(keeper)).to match_array [[public_set.id, public_entry.id],
                                                [hidden_set.id, public_entry.id]]
      expect(entry_ids(nil, "collection_id" => deleted_set.id)).to be == []
      expect(entry_ids(keeper, "collection_id" => deleted_set.id)).to be == []
      path = "/api/collection-media-entry-arcs/"
      expect(client_for(keeper).get(path + arc_of_deleted_entry.id).status).to be == 404
    end
  end
end
