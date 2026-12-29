require "spec_helper"

# Every query parameter is parsed as JSON. A parsed value ends up in an SQL
# expression, so it has to be a plain value. Only meta_keys, order and
# filter_by may carry a structure, and only a flat one.
describe "structured values in query parameters" do
  let(:media_entries_relation) { "/api/media-entries/" }
  let(:collections_relation) { "/api/collections/" }

  # a plain client: the JSON-ROA client sends only the parameters of a template
  def status_for(path, params)
    plain_faraday_json_client
      .get(path, params.transform_values { |v| v.is_a?(String) ? v : v.to_json })
      .status
  end

  let(:structure) { { "a" => "b" } }

  context "a structure where a plain value is required" do
    it "is rejected for collection_id of media-entries" do
      expect(status_for(media_entries_relation, "collection_id" => structure)).to be == 422
    end

    it "is rejected for collection_id of collections" do
      expect(status_for(collections_relation, "collection_id" => structure)).to be == 422
    end

    it "is rejected for a boolean parameter" do
      expect(status_for(media_entries_relation, "public_get_metadata_and_previews" => structure)).to be == 422
    end

    it "is rejected for a list in a parameter that takes a plain value" do
      expect(status_for(media_entries_relation, "collection_id" => [SecureRandom.uuid])).to be == 422
    end

    it "is rejected inside meta_keys" do
      expect(status_for(media_entries_relation, "meta_keys" => ["madek_core:title", structure])).to be == 422
    end

    it "is rejected inside order" do
      expect(status_for(media_entries_relation, "order" => [["arc", structure, "desc"]])).to be == 422
    end

    it "is rejected as value of a media_files filter" do
      filter = { media_files: [{ key: "content_type", value: structure }] }
      expect(status_for(media_entries_relation, "filter_by" => filter)).to be == 422
    end

    it "is rejected as value of a meta_data filter" do
      filter = { meta_data: [{ key: "madek_core:title", value: structure }] }
      expect(status_for(media_entries_relation, "filter_by" => filter)).to be == 422
    end

    it "is rejected as key of a meta_data filter" do
      filter = { meta_data: [{ key: structure }] }
      expect(status_for(media_entries_relation, "filter_by" => filter)).to be == 422
    end

    it "is rejected as value of a permissions filter of media-entries" do
      filter = { permissions: [{ key: "responsible_user", value: structure }] }
      expect(status_for(media_entries_relation, "filter_by" => filter)).to be == 422
    end

    it "is rejected as value of a permissions filter of collections" do
      filter = { permissions: [{ key: "responsible_user", value: structure }] }
      expect(status_for(collections_relation, "filter_by" => filter)).to be == 422
    end

    it "is rejected as search" do
      expect(status_for(media_entries_relation, "filter_by" => { search: structure })).to be == 422
    end

    it "is rejected when filter_by is a list" do
      expect(status_for(media_entries_relation, "filter_by" => [structure])).to be == 422
    end
  end

  context "the structures the API takes" do
    it "accepts a filter_by with flat entries" do
      filter = { media_files: [{ key: "content_type", value: "image/jpeg" }],
                 meta_data: [{ key: "madek_core:title", match: "nothing with this title" }],
                 permissions: [{ key: "public", value: "true" }],
                 search: "nothing like this" }
      expect(status_for(media_entries_relation, "filter_by" => filter)).to be == 200
    end

    it "accepts an order given as a list of lists" do
      order = [["media_entry", "created_at", "desc"], ["MetaDatum::Text", "madek_core:title", "asc"]]
      expect(status_for(media_entries_relation, "order" => order)).to be == 200
    end

    it "accepts plain values" do
      expect(status_for(media_entries_relation,
                        "public_get_metadata_and_previews" => true, "page" => 0, "order" => "desc")).to be == 200
    end
  end
end
