(ns madek.api.authentication.basic
  (:require
   [cider-ci.open-session.bcrypt :refer [checkpw]]
   [clojure.java.jdbc :as jdbc]
   [clojure.tools.logging :as logging]
   [logbug.debug :as debug]
   [logbug.thrown :as thrown]
   [madek.api.authentication.token :as token-authentication]
   [madek.api.constants :refer [presence]]
   [madek.api.utils.rdbms :as rdbms]
   [taoensso.timbre :refer [debug info warn error spy]])
  (:import
   [java.util Base64]))

(defn- get-api-client-by-login [login]
  (->> (jdbc/query (rdbms/get-ds)
                   [(str "SELECT * FROM api_clients WHERE login = ?") login])
       (map #(assoc % :type "ApiClient"))
       first))

(defn base64-decode [^String encoded]
  (String. (.decode (Base64/getDecoder) encoded)))

(defn extract [request]
  (logging/debug 'extract (select-keys request [:uri :request-method]))
  (try (when-let [auth-header (-> request :headers :authorization)]
         (when (re-matches #"(?i)^basic\s+.+$" auth-header)
           (let [decoded-val (base64-decode (last (re-find #"(?i)^basic (.*)$" auth-header)))
                 [username password] (clojure.string/split (str decoded-val) #":" 2)]
             {:username username :password password})))
       (catch Exception _
         (logging/warn "failed to extract basic-auth properties because" _))))

;; Users can no longer authenticate with their password (it would bypass a
;; second factor in the auth service); they use API tokens instead.
(defn api-client-password-authentication [login password handler request]
  (let [api-client (get-api-client-by-login login)
        digest (some-> api-client :password_digest presence)]
    (if (and digest password (checkpw password digest))
      (handler (assoc request
                      :authenticated-entity api-client
                      :authentication-method "Basic Authentication"))
      {:status 401
       :body (str "Basic authentication accepts API tokens or API client "
                  "credentials only; user passwords are not supported.")})))

(defn authenticate [request handler]
  "Authenticate with the following rules:
  * carry on of there is no auth header with request as is,
  * an API token as username or password authenticates its user,
  * return 403 if we find the token but the scope does not suffice,
  * an API client login with matching password authenticates the API client,
  * return 401 otherwise, user passwords are not accepted,
  * carry on by adding :authenticated-entity to the request."
  (let [{username :username password :password} (extract request)]
    (if-not username
      (handler request); carry on without authenticated entity
      (if-let [user-token (token-authentication/find-user-token-by-some-secret
                           [username password])]
        (token-authentication/authenticate user-token handler request)
        (api-client-password-authentication username password handler request)))))

(defn wrap [handler]
  (fn [request]
    (authenticate request handler)))

;### Debug ####################################################################
;(debug/debug-ns *ns*)
