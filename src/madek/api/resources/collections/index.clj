(ns madek.api.resources.collections.index
  (:require
   [clojure.java.jdbc :as jdbc]
   [clojure.tools.logging :as logging]
   [compojure.core :as cpj]
   [logbug.catcher :as catcher]
   [logbug.debug :as debug]
   [madek.api.pagination :as pagination]
   [madek.api.resources.collections.advanced-filter.permissions :as permissions]
   [madek.api.resources.media-resources.visibility :as visibility]
   [madek.api.utils.rdbms :as rdbms]
   [madek.api.utils.sql :as sql]))

;### collection_id ############################################################

;; The sets inside a set: the caller has to be allowed to view that set, too,
;; and it is not deleted.
(defn- filter-by-collection-id
  [sqlmap {:keys [collection_id] :as query-params} authenticated-entity]
  (cond-> sqlmap
    (seq collection_id)
    (-> (sql/merge-join [:collection_collection_arcs :cca]
                        [:= :cca.child_id :collections.id])
        (sql/merge-join [:collections :cca_parent]
                        [:= :cca_parent.id :cca.parent_id])
        (sql/merge-where [:= :cca.parent_id collection_id])
        (sql/merge-where (visibility/not-deleted-condition :cca_parent))
        (sql/merge-where (visibility/viewable-condition
                          "collections" :cca_parent authenticated-entity)))))

;### query ####################################################################

(def ^:private base-query
  (-> (sql/select :collections.id, :collections.created_at)
      (sql/from :collections)
      (sql/merge-where [:or
                        [:= :collections.deleted_at nil]
                        [:> :collections.deleted_at (sql/raw "now()")]])))

(defn- set-order [query query-params]
  (if (some #{"desc"} [(-> query-params :order)])
    (-> query (sql/order-by [:collections.created-at :desc]))
    (-> query (sql/order-by [:collections.created-at :asc]))))

(defn- build-query [request]
  (let [query-params (:query-params request)
        authenticated-entity (:authenticated-entity request)]
    (-> base-query
        ; what the caller may view, whatever the request asks for
        (sql/merge-where (visibility/viewable-condition
                          "collections" authenticated-entity))
        (set-order query-params)
        (filter-by-collection-id query-params authenticated-entity)
        (permissions/filter-by-query-params query-params
                                            authenticated-entity)
        (permissions/sql-filter-by (:permissions (:filter_by query-params)))
        (pagination/add-offset-with-lookahead-for-honeysql query-params)
        sql/format)))

(defn- query-index-resources [request]
  (jdbc/query (rdbms/get-ds) (build-query request)))

;### index ####################################################################

(defn get-index [request]
  (catcher/with-logging {}
    (pagination/paginated-response
     :collections
     {:collections (query-index-resources request)})))

;### Debug ####################################################################
;(debug/debug-ns *ns*)
;(debug/wrap-with-log-debug #'filter-by-permissions)
;(debug/wrap-with-log-debug #'build-query)
