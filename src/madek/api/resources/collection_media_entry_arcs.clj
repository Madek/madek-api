(ns madek.api.resources.collection-media-entry-arcs
  (:require
   [clojure.java.jdbc :as jdbc]
   [clojure.tools.logging :as logging]
   [compojure.core :as cpj]
   [logbug.catcher :as catcher]
   [logbug.debug :as debug :refer [I> I>>]]
   [madek.api.constants :refer [presence]]
   [madek.api.pagination :as pagination]
   [madek.api.resources.media-resources.visibility :as visibility]
   [madek.api.utils.rdbms :as rdbms]
   [madek.api.utils.sql :as sql]))

;; A relation is shown to a caller who may view both of its ends: the set and
;; the media entry. Neither of the two is deleted.
(defn- viewable-arcs-query [authenticated-entity]
  (-> (sql/select :collection_media_entry_arcs.*)
      (sql/from :collection_media_entry_arcs)
      (sql/merge-join [:collections :arc_collection]
                      [:= :arc_collection.id :collection_media_entry_arcs.collection_id])
      (sql/merge-join [:media_entries :arc_media_entry]
                      [:= :arc_media_entry.id :collection_media_entry_arcs.media_entry_id])
      (sql/merge-where (visibility/not-deleted-condition :arc_collection))
      (sql/merge-where (visibility/not-deleted-condition :arc_media_entry))
      (sql/merge-where (visibility/viewable-condition
                        "collections" :arc_collection authenticated-entity))
      (sql/merge-where (visibility/viewable-condition
                        "media_entries" :arc_media_entry authenticated-entity))))

(defn arc-query [request]
  (-> (viewable-arcs-query (:authenticated-entity request))
      (sql/merge-where [:= :collection_media_entry_arcs.id (-> request :params :id)])
      sql/format))

(defn arc [request]
  (when-let [arc (->> (arc-query request)
                      (jdbc/query (rdbms/get-ds))
                      first)]
    {:body arc}))

(defn arcs-query [query-params authenticated-entity]
  (let [collection-id (-> query-params :collection_id presence)
        media-entry-id (-> query-params :media_entry_id presence)]
    (-> (viewable-arcs-query authenticated-entity)
        (#(if collection-id
            (sql/merge-where % [:= :collection_media_entry_arcs.collection_id collection-id]) %))
        (#(if media-entry-id
            (sql/merge-where % [:= :collection_media_entry_arcs.media_entry_id media-entry-id]) %))
        (pagination/add-offset-with-lookahead-for-honeysql query-params)
        sql/format)))

(defn arcs [request]
  (pagination/paginated-response
   :collection-media-entry-arcs
   {:collection-media-entry-arcs
    (jdbc/query (rdbms/get-ds)
                (arcs-query (:query-params request)
                            (:authenticated-entity request)))}))

(def routes
  (cpj/routes
   (cpj/GET "/collection-media-entry-arcs/:id" [] #'arc)
   (cpj/GET "/collection-media-entry-arcs/" [] #'arcs)))

;### Debug ####################################################################
;(debug/debug-ns *ns*)
