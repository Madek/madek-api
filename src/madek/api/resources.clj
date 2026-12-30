(ns madek.api.resources
  (:require
   [clojure.java.jdbc :as jdbc]
   [clojure.tools.logging :as logging]
   [compojure.core :as cpj]
   [logbug.catcher :as catcher]
   [logbug.debug :as debug]
   [madek.api.authorization :refer [authorized?]]
   [madek.api.resources.auth-info :as auth-info]
   [madek.api.resources.collection-media-entry-arcs :as collection-media-entry-arcs]
   [madek.api.resources.collections :as collections]
   [madek.api.resources.delegations.main :as delegations]
   [madek.api.resources.groups :as groups]
   [madek.api.resources.keywords :as keywords]
   [madek.api.resources.media-entries :as media-entries]
   [madek.api.resources.media-entries.media-entry :refer [get-media-entry-for-preview]]
   [madek.api.resources.media-files :as media-files]
   [madek.api.resources.meta-data :as meta-data]
   [madek.api.resources.meta-keys :as meta-keys]
   [madek.api.resources.people :as people]
   [madek.api.resources.previews :as previews]
   [madek.api.resources.roles :as roles]
   [madek.api.resources.shared :as shared]
   [madek.api.resources.users :as users]
   [madek.api.resources.vocabularies :as vocabularies]
   [madek.api.resources.vocabularies.permissions :as vocabulary-permissions]
   [madek.api.utils.rdbms :as rdbms :refer [get-ds]]))

;### wrap media resource ######################################################

(defn- get-media-resource
  ([request]
   (catcher/with-logging {}
     (or (get-media-resource request :media_entry_id "media_entries" "MediaEntry")
         (get-media-resource request :collection_id "collections" "Collection"))))
  ([request id-key table-name type]
   (when-let [id (-> request :params id-key)]
     (when-let [resource (-> (jdbc/query (get-ds)
                                         [(str "SELECT * FROM " table-name "
                                               WHERE id = ?") id]) first)]
       (assoc resource :type type :table-name table-name)))))

(def ^:private get-media-resource-dispatcher
  (cpj/routes
   (cpj/GET "/media-entries/:media_entry_id*" _ get-media-resource)
   (cpj/GET "/collections/:collection_id*" _ get-media-resource)
   (cpj/GET "/previews/:preview_id*" _ #(assoc (get-media-entry-for-preview %)
                                               :type "MediaEntry"
                                               :table-name "media_entries"))))

(defn- add-media-resource [request handler]
  (if-let [media-resource (get-media-resource-dispatcher request)]
    (let [request-with-media-resource (assoc request :media-resource media-resource)]
      (handler request-with-media-resource))
    (let [response-for-not-found-media-resource {:status 404}]
      ((cpj/routes
        (cpj/ANY "/media-entries/:id*" _ response-for-not-found-media-resource)
        (cpj/ANY "/collections/:id*" _ response-for-not-found-media-resource)
        (cpj/ANY "*" _ handler)) request))))

(defn- wrap-add-media-resource [handler]
  (fn [request]
    (add-media-resource request handler)))

(defn- wrap-check-uuid-syntax-conformity [handler]
  (letfn [(return-422-if-not-uuid-conform [request]
            (if (re-find shared/uuid-matcher (-> request :params :resource_id))
              handler
              {:status 422
               :body {:message "The format of the id must be that of an UUID!"}}))]
    (cpj/routes
     (cpj/ANY "/media-entries/:resource_id*" _ return-422-if-not-uuid-conform)
     (cpj/ANY "/collections/:resource_id*" _ return-422-if-not-uuid-conform)
     (cpj/ANY "/previews/:resource_id*" _ return-422-if-not-uuid-conform)
     (cpj/ANY "/media-files/:resource_id*" _ return-422-if-not-uuid-conform)
     (cpj/ANY "/meta-data/:resource_id*" _ return-422-if-not-uuid-conform)
     (cpj/ANY "/meta-data-people/:resource_id*" _ return-422-if-not-uuid-conform)
     (cpj/ANY "/keywords/:resource_id*" _ return-422-if-not-uuid-conform)
     (cpj/ANY "*" _ handler))))

;### wrap meta-datum with media-resource#######################################

(defn query-meta-datum [request]
  (let [id (-> request :params :meta_datum_id)]
    (or (-> (jdbc/query (get-ds)
                        [(str "SELECT * FROM meta_data "
                              "WHERE id = ? ") id])
            first)
        (throw (IllegalStateException. (str "We expected to find a MetaDatum for "
                                            id " but did not."))))))

(defn- query-media-resource-for-meta-datum [meta-datum]
  (or (when-let [id (:media_entry_id meta-datum)]
        (get-media-resource {:params {:media_entry_id id}}
                            :media_entry_id "media_entries" "MediaEntry"))
      (when-let [id (:collection_id meta-datum)]
        (get-media-resource {:params {:collection_id id}}
                            :collection_id "collections" "Collection"))
      (throw (IllegalStateException. (str "Getting the resource for "
                                          meta-datum "
                                          is not implemented yet.")))))

;; /meta-data-people/:id names a link between a meta datum and a person. It is
;; authorized like the meta datum it belongs to.
(defn- query-meta-datum-of-person-link [request]
  (when-let [link (-> (jdbc/query (get-ds)
                                  [(str "SELECT meta_datum_id FROM meta_data_people "
                                        "WHERE id = ? ") (-> request :params :meta_datum_id)])
                      first)]
    (-> (jdbc/query (get-ds)
                    [(str "SELECT * FROM meta_data "
                          "WHERE id = ? ") (:meta_datum_id link)])
        first)))

(def ^:private query-meta-datum-dispatcher
  (cpj/routes
   (cpj/GET "/meta-data/:meta_datum_id*" [meta_datum_id] query-meta-datum)
   (cpj/GET "/meta-data-people/:meta_datum_id" [meta_datum_id] query-meta-datum-of-person-link)))

(defn- add-meta-datum-with-media-resource [request handler]
  (if-let [meta-datum (query-meta-datum-dispatcher request)]
    (let [media-resource (query-media-resource-for-meta-datum meta-datum)]
      (handler (assoc request
                      :meta-datum meta-datum
                      :media-resource media-resource)))
    (handler request)))

(defn- wrap-add-meta-datum-with-media-resource [handler]
  (fn [request]
    (add-meta-datum-with-media-resource request handler)))

;### wrap authorize ###########################################################

(defn- public? [resource]
  (-> resource :get_metadata_and_previews boolean))

;; A meta datum is shown to a caller who may view its vocabulary: the
;; vocabulary is public, or the caller has a view permission for it. The list
;; of the meta data of a resource applies the same rule, see
;; madek.api.resources.meta-data.index.
(defn- vocabulary-viewable? [meta-datum auth-entity]
  (when-let [vocabulary (-> (jdbc/query (get-ds)
                                        [(str "SELECT vocabularies.id, vocabularies.enabled_for_public_view "
                                              "FROM vocabularies "
                                              "JOIN meta_keys ON meta_keys.vocabulary_id = vocabularies.id "
                                              "WHERE meta_keys.id = ? ") (:meta_key_id meta-datum)])
                            first)]
    (boolean
     (or (:enabled_for_public_view vocabulary)
         (some #{(:id vocabulary)}
               (vocabulary-permissions/accessible-vocabulary-ids (:id auth-entity)))))))

(defn- authorize-request-for-handler [request handler]
  (if-let [media-resource (:media-resource request)]
    (let [auth-entity (:authenticated-entity request)
          refused {:status (if auth-entity 403 401)}]
      (cond
        ; the media resource: public, or viewable by the signed-in caller
        (not (or (public? media-resource)
                 (and auth-entity (authorized? auth-entity media-resource))))
        refused

        ; a meta datum of it: its vocabulary, too
        (and (:meta-datum request)
             (not (vocabulary-viewable? (:meta-datum request) auth-entity)))
        refused

        :else (handler request)))
    (let [response {:status 500 :body "No media-resource in request."}]
      (logging/warn 'authorize-request-for-handler response (select-keys request [:uri :request-method]))
      response)))

(defn- dispatch-authorize [request handler]
  ((cpj/routes
    (cpj/GET "/media-entries/:media_entry_id*" _ #(authorize-request-for-handler % handler))
    (cpj/GET "/collections/:collection_id*" _ #(authorize-request-for-handler % handler))
    (cpj/GET "/meta-data/:meta_datum_id*" _ #(authorize-request-for-handler % handler))
    (cpj/GET "/meta-data-people/:meta_datum_id" _ #(if (:media-resource %)
                                                     (authorize-request-for-handler % handler)
                                                     {:status 404}))
    (cpj/GET "/previews/:preview_id*" _ #(authorize-request-for-handler % handler))
    (cpj/ANY "*" _ handler)) request))

(defn- wrap-authorization [handler]
  (fn [request]
    (dispatch-authorize request handler)))

;### a few redirects ##########################################################

(defn redirect-to-meta-datum-data-stream
  [{{media-entry-id :media_entry_id
     meta-key-id :meta_key_id} :route-params
    context :context :as request}]
  (logging/debug request)
  ; no redirect for a meta datum of a vocabulary that the caller may not view:
  ; the answer is the same as for a meta datum that does not exist
  (when-let [meta-datum (-> (jdbc/query (get-ds)
                                        [(str "SELECT id, meta_key_id FROM meta_data "
                                              "WHERE media_entry_id = ? "
                                              "AND meta_key_id = ?") media-entry-id meta-key-id])
                            first)]
    (when (vocabulary-viewable? meta-datum (:authenticated-entity request))
      (ring.util.response/redirect (str context "/meta-data/" (:id meta-datum) "/data-stream")))))

(defn redirect-to-media-file-data-stream
  [{{media-entry-id :media_entry_id} :route-params
    context :context :as request}]
  (logging/debug request)
  (if-let [media-file-id (-> (jdbc/query (get-ds)
                                         [(str "SELECT id FROM media_files "
                                               "WHERE media_entry_id = ? ") media-entry-id])
                             first :id)]
    (ring.util.response/redirect (str context "/media-files/" media-file-id "/data-stream"))))

;### ##### ####################################################################

(defn wrap-api-routes [default-handler]
  (-> (cpj/routes
       (cpj/GET "/media-entries/:media_entry_id/meta-data/:meta_key_id/data-stream" _ redirect-to-meta-datum-data-stream)
       (cpj/GET "/media-entries/:media_entry_id/media-file/data-stream" _ redirect-to-media-file-data-stream)
       (cpj/GET "/auth-info" _ auth-info/routes)
       (cpj/ANY "/:media_resource_type/:id/meta-data/" _ meta-data/routes)
       (cpj/ANY "/collection-media-entry-arcs/*" _ collection-media-entry-arcs/routes)
       (cpj/ANY "/collections*" _ collections/routes)
       (cpj/ANY "/delegations/*" _ delegations/routes)
       (cpj/ANY "/groups/*" _ groups/routes)
       (cpj/ANY "/keywords/:keyword_id*" _ keywords/routes)
       (cpj/ANY "/media-entries*" _ media-entries/routes)
       (cpj/ANY "/media-files/:media_file_id*" _ media-files/routes)
       (cpj/ANY "/meta-data/:meta_datum_id*" _ meta-data/routes)
       (cpj/ANY "/meta-data-people/:meta_datum_id" _ meta-data/routes)
       (cpj/ANY "/meta-keys/*" _ meta-keys/routes)
       (cpj/ANY "/people/*" _ people/routes)
       (cpj/ANY "/roles/*" _ roles/routes)
       (cpj/ANY "/previews/:preview_id*" _ previews/routes)
       (cpj/ANY "/users/*" _ users/routes)
       (cpj/ANY "/vocabularies/*" _ vocabularies/routes)
       (cpj/ANY "*" _ default-handler))
      wrap-authorization
      wrap-add-media-resource
      wrap-add-meta-datum-with-media-resource
      wrap-check-uuid-syntax-conformity))

;### Debug ####################################################################
;(debug/debug-ns *ns*)
