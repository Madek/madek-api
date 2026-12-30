(ns madek.api.resources.media-resources.visibility
  "What a caller may view, as a condition for a query.

  The lists of media entries and of sets and the relations between them use
  it. It is the rule that madek.api.resources.media-resources.permissions
  applies to a single resource: the resource is public, or the caller is
  responsible for it (as a person or as a member of the responsible
  delegation), or it is entrusted to the caller (directly, through a group, or
  as an API client)."
  (:require
   [madek.api.utils.sql :as sql]))

(def ^:private view-permission "get_metadata_and_previews")

(def ^:private names
  {"media_entries" {:fk "media_entry_id"
                    :user-permissions :media_entry_user_permissions
                    :group-permissions :media_entry_group_permissions
                    :api-client-permissions :media_entry_api_client_permissions}
   "collections" {:fk "collection_id"
                  :user-permissions :collection_user_permissions
                  :group-permissions :collection_group_permissions
                  :api-client-permissions :collection_api_client_permissions}})

(defn- col [table-or-alias column]
  (keyword (str (name table-or-alias) "." (name column))))

(defn- user-permission-exists [table alias user-id]
  (let [{:keys [fk user-permissions]} (names table)]
    [:exists (-> (sql/select true)
                 (sql/from [user-permissions :vis_up])
                 (sql/merge-where [:= (col :vis_up fk) (col alias :id)])
                 (sql/merge-where [:= (col :vis_up view-permission) true])
                 (sql/merge-where [:= :vis_up.user_id user-id]))]))

(defn- group-permission-exists [table alias user-id]
  (let [{:keys [fk group-permissions]} (names table)]
    [:exists (-> (sql/select true)
                 (sql/from [group-permissions :vis_gp])
                 (sql/merge-join [:groups_users :vis_gu]
                                 [:= :vis_gu.group_id :vis_gp.group_id])
                 (sql/merge-where [:= (col :vis_gp fk) (col alias :id)])
                 (sql/merge-where [:= (col :vis_gp view-permission) true])
                 (sql/merge-where [:= :vis_gu.user_id user-id]))]))

(defn- api-client-permission-exists [table alias api-client-id]
  (let [{:keys [fk api-client-permissions]} (names table)]
    [:exists (-> (sql/select true)
                 (sql/from [api-client-permissions :vis_ap])
                 (sql/merge-where [:= (col :vis_ap fk) (col alias :id)])
                 (sql/merge-where [:= (col :vis_ap view-permission) true])
                 (sql/merge-where [:= :vis_ap.api_client_id api-client-id]))]))

(defn- member-of-responsible-delegation [alias user-id]
  (let [delegation-id (col alias :responsible_delegation_id)]
    [:or
     [:exists (-> (sql/select true)
                  (sql/from [:delegations_users :vis_du])
                  (sql/merge-where [:= :vis_du.delegation_id delegation-id])
                  (sql/merge-where [:= :vis_du.user_id user-id]))]
     [:exists (-> (sql/select true)
                  (sql/from [:delegations_groups :vis_dg])
                  (sql/merge-join [:groups_users :vis_dgu]
                                  [:= :vis_dgu.group_id :vis_dg.group_id])
                  (sql/merge-where [:= :vis_dg.delegation_id delegation-id])
                  (sql/merge-where [:= :vis_dgu.user_id user-id]))]]))

(defn not-deleted-condition
  "The condition for the media entry or set that is named `alias` in the query
  not to be deleted. The lists of media entries and of sets have it in their
  base queries; a query that joins one of the two has to add it."
  [alias]
  [:or
   [:= (col alias :deleted_at) nil]
   [:> (col alias :deleted_at) (sql/raw "now()")]])

(defn viewable-condition
  "The condition for `table` (\"media_entries\" or \"collections\"), which is
  named `alias` in the query, to be viewable by `auth-entity`. Without an
  authenticated entity only what is public is viewable."
  ([table auth-entity]
   (viewable-condition table table auth-entity))
  ([table alias {id :id type :type}]
   (assert (contains? names table))
   (let [public [:= (col alias view-permission) true]]
     (case type
       "User" [:or
               public
               [:= (col alias :responsible_user_id) id]
               (member-of-responsible-delegation alias id)
               (user-permission-exists table alias id)
               (group-permission-exists table alias id)]
       "ApiClient" [:or
                    public
                    (api-client-permission-exists table alias id)]
       public))))
