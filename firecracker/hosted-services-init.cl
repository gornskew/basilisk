;;; hosted-services-init.cl -- the init of a HOSTED microVM: one Gendl
;;; (or GDL) image carrying the prompt lab's deployed-application runtime
;;; and nothing a visitor could drive.  Installed by the hangar's rootfs
;;; build as the image's services-init hook, which run-gendl-services loads
;;; once HTTP and lisply are up.
;;;
;;; Two ways in, by the kernel command line:
;;;
;;;   A COLD BOOT carries the deployment's settings and is activated at
;;;   once: hosted.gate=<url> (the gate's Messages door), hosted.lab=<name>
;;;   (the lab's name at the gate), hosted.lock=<text> (a password that
;;;   shuts the lab's own doors; the deployed doors are not behind it).
;;;
;;;   A TEMPLATE (hosted.template=1) loads the lab -- the long part, the
;;;   lab compiled from source -- and stops there, printing "template
;;;   ready"; the hangar snapshots it.  Every clone restored from the
;;;   snapshot is then activated by the hangar over lisply:
;;;   (gdl-user::hosted-activate! :gate .. :lab .. :lock .. :ip .. :gw .. :epoch ..)
;;;   which hands the clone's address, clock and disk to the guest's init
;;;   (/run/hosted/activate), waits for its own disk at /data, reseeds the
;;;   random states every clone shares with the template, points the lab
;;;   at /data and publishes.
;;;
;;; hosted.engine=solid makes it the solids lab's runtime (its prefix and
;;; engine); gendl otherwise.  The deployment itself is on the data disk
;;; at /data/prompt-lab-deployed/.

(in-package :gdl-user)

(load-quicklisp)

(defun hosted-arg (key)
  "The value of KEY=... on the kernel command line, or nil."
  (let* ((cmdline (with-open-file (in "/proc/cmdline" :if-does-not-exist nil)
                    (if in (read-line in nil "") "")))
         (needle (concatenate 'string key "="))
         (start (search needle cmdline)))
    (when start
      (let* ((from (+ start (length needle)))
             (end (or (position #\Space cmdline :start from) (length cmdline)))
             (value (string-trim '(#\Newline #\Return) (subseq cmdline from end))))
        (and (plusp (length value)) value)))))

(dolist (dir '("/opt/hosted/demos/" "/opt/hosted/monocle/"))
  (pushnew dir ql:*local-project-directories* :test #'equalp))
(ql:register-local-projects)
(ql:quickload :prompt-lab)

;; the lab's page (the sheet) as well as its runtime: one snapshot serves a
;; deployment's runtime and a private session's full lab (hosted-activate!
;; :mode :session).  Only where the image's gwl has the Datastar layer and
;; its sluice the tiles, as the stacks' inits load it.
(handler-case
    (let ((mixin (or (find-symbol "DATASTAR-MIXIN" :gwl) (find-symbol "datastar-mixin" :gwl)))
          (tiles (and (find-package :sluice)
                      (or (find-symbol "NORMALIZE-TILES" :sluice) (find-symbol "normalize-tiles" :sluice)))))
      (when (and mixin tiles (fboundp tiles))
        (ql:quickload :prompt-lab-sheet)))
  (error (e) (format t "~&[hosted-init] the lab's sheet not loaded (private sessions unavailable): ~a~%" e)))

(defun hosted-case (name)
  "NAME, written in upper case, as this Lisp's reader names symbols: GDL's
Allegro runs in modern (case-sensitive, lower-case) mode, and an
upper-case name there is another symbol."
  (if (string= (symbol-name 'hosted-case) "HOSTED-CASE") name (string-downcase name)))
(defun hosted-find (name package)
  (and (find-package package) (find-symbol (hosted-case name) package)))
(defun hosted-lab-symbol (name) (intern (hosted-case name) :prompt-lab))
(defun hosted-set (name value) (setf (symbol-value (hosted-lab-symbol name)) value))

;; What every runtime of this rootfs shares: the lab's own doors shut (no
;; sessions, no agent, no browsing), tolls taken through the gate, and
;; the books kept by the lab, not here.  The engine is set, never read
;; from the image: :solid when the kernel line names the solids lab,
;; :gendl otherwise.  The lab's default reads the image's :smlib feature,
;; which the Gendl images carry too since 2026-11-30; read that way, a
;; plain runtime took itself for the solids lab and found none of its
;; deployments.
(hosted-set "*ARCHIVE-ROOT*" nil)
(hosted-set "*PASSWORD-FILE*" nil)
(hosted-set "*EXTERNAL-AGENT?*" nil)
(hosted-set "*BROWSING?*" nil)
(hosted-set "*TOLL-PROVIDER*" :stripe)
(hosted-set "*DEPLOYMENT-PAYMENTS?*" t)
(when (hosted-find "*BOOKS?*" :prompt-lab) (hosted-set "*BOOKS?*" nil))
(cond ((equal (hosted-arg "hosted.engine") "solid")
       (hosted-set "*URL-PREFIX*" "/prompt-lab/solid")
       (hosted-set "*ENGINE*" :solid))
      (t (hosted-set "*ENGINE*" :gendl)))

;; THE DOORS A RUNTIME DOES NOT OPEN (2026-11-23).  A deployed application
;; offers its own addresses and nothing a developer works through; a
;; private session's lab offers the lab's.  What a Gendl image publishes
;; for its developer -- the browsers and portals, the classic form door,
;; the make door, the remote-object doors, and the developer children every
;; page carries under its own /sessions/ address -- is answered here as an
;; address that does not exist, by a filter the web server runs ahead of
;; every lookup.  A deployment that needs one of them names it on its
;; kernel line (hosted.open=/path,/path) or at activation (:open).
(defparameter *hosted-closed-paths*
  '("/sluice" "/sluice-demo" "/geysr" "/yayao" "/make" "/answer" "/color-map" "/color-palette"
    "/test-view" "/make-remote-object" "/send-remote-message" "/send-remote-output"
    "/fetch-remote-input" "/unbind-slots" "/delete-remote-object")
  "Paths a hosted runtime answers as not existing, with any path under them.")

(defparameter *hosted-closed-prefixes* '("/geysr-static" "/demos/robot")
  "Path prefixes a hosted runtime answers as not existing.")

(defparameter *hosted-open-paths* nil
  "Paths of *hosted-closed-paths* this deployment keeps open (hosted.open).")

(defun hosted-closed-path-p (path)
  "True for PATH, a request's decoded path, when this runtime does not open it."
  (and (stringp path)
       (not (member path *hosted-open-paths* :test #'string=))
       (or (some (lambda (p)
                   (and (not (member p *hosted-open-paths* :test #'string=))
                        (or (string= path p)
                            (and (> (length path) (length p))
                                 (string= p path :end2 (length p))
                                 (char= (char path (length p)) #\/)))))
                 *hosted-closed-paths*)
           (some (lambda (p) (and (>= (length path) (length p)) (string= p path :end2 (length p))))
                 *hosted-closed-prefixes*)
           (search "/$$" path))))

(defun hosted-door-filter (req)
  "The web server's filter: a request for a closed path is looked up as an
address nothing answers, so the server answers it as it answers any
unknown address."
  (let ((path (ignore-errors (net.aserve::request-decoded-uri-path req))))
    (when (hosted-closed-path-p path)
      (setf (net.aserve::request-decoded-uri-path req) "/hosted-closed")))
  nil)

(defun hosted-close-doors! (&optional open)
  "Put hosted-door-filter on every server, OPEN (a list of paths, or a
comma-separated string) kept open."
  (setq *hosted-open-paths*
        (if (stringp open)
            (remove "" (mapcar (lambda (s) (string-trim " " s)) (uiop:split-string open :separator ","))
                    :test #'string=)
            open))
  (gwl:with-all-servers (server)
    (pushnew 'hosted-door-filter (net.aserve:wserver-filters server))))

;; at load, so the template and every clone restored from it carry it
(hosted-close-doors! (hosted-arg "hosted.open"))

(defun hosted-configure (gate lab lock)
  "Point the lab at the deployment's disk and set what is this clone's:
the gate, the lab's name there, the password on the lab's own doors."
  (ensure-directories-exist "/data/prompt-lab/")
  (ensure-directories-exist "/data/prompt-lab-deployed/")
  (hosted-set "*WORKSPACE-ROOT*" "/data/prompt-lab/")
  (hosted-set "*DEPLOYED-ROOT*" "/data/prompt-lab-deployed/")
  (hosted-set "*PASSWORD*" (or lock "hosted"))
  (hosted-set "*MESSAGES-URL*" (or gate "http://transporter-room/llm/messages"))
  ;; the gate's ledgers are keyed by the lab's name: this VM reports its
  ;; compiles and runs, and opens its tolls, under the lab's own name
  (when lab
    (if (hosted-find "*LAB-NAME*" :prompt-lab)
        (hosted-set "*LAB-NAME*" lab)
        (setf (symbol-function (hosted-lab-symbol "DEPLOYMENT-LAB-NAME")) (lambda () lab)))))

(defun hosted-publish ()
  (funcall (hosted-lab-symbol "PUBLISH-PROMPT-LAB!"))
  (format t "~&[hosted-init] hosted runtime up at ~a; gate ~a; lab ~a; deployments: ~a~%"
          (symbol-value (hosted-lab-symbol "*URL-PREFIX*"))
          (symbol-value (hosted-lab-symbol "*MESSAGES-URL*"))
          (funcall (hosted-lab-symbol "DEPLOYMENT-LAB-NAME"))
          (mapcar (lambda (r) (gethash "name" r))
                  (funcall (hosted-lab-symbol "DEPLOYMENT-RECORDS"))))
  (finish-output)
  (with-open-file (out "/run/hosted/up" :direction :output :if-exists :supersede :if-does-not-exist :create)
    (write-line "up" out)))

(defvar *hosted-activated-at* nil "When this clone was activated (universal time).")

(defun hosted-configure-session (gate lab token &key front id monetize author standing)
  "A PRIVATE SESSION's lab: the whole lab, page and agent, for one author
the gate allows it, its sessions, archive and files on the VM's own disk,
behind TOKEN -- the lab's password, which the private front hands the
author's browser and nobody else -- with no human check (the front asked
the gate) and no public listing beyond the VM.  Tolls are test payments
here, for the author's own previews.  MONETIZE (the gate allowed the
author to sell when the session opened) offers Monetize and closed
source: a web app is deployed through
the private front at FRONT, the session ID and TOKEN its credentials there
(the lab's *deploy-front*), and taken by card; the front keeps the
deployment and its books, and this VM books nothing."
  (ensure-directories-exist "/data/prompt-lab/")
  (ensure-directories-exist "/data/archive/")
  (ensure-directories-exist "/data/prompt-lab-deployed/")
  (hosted-set "*WORKSPACE-ROOT*" "/data/prompt-lab/")
  (hosted-set "*ARCHIVE-ROOT*" "/data/archive/")
  (hosted-set "*DEPLOYED-ROOT*" "/data/prompt-lab-deployed/")
  (hosted-set "*PASSWORD-FILE*" nil)
  (hosted-set "*PASSWORD*" token)
  (hosted-set "*UNLOCK-TOKEN*" nil)
  ;; every page instance here is the author's: behind the lock too (a
  ;; deployment's VM leaves its instances public; a lab without the switch
  ;; skips it)
  (when (hosted-find "*LOCK-INSTANCES?*" :prompt-lab) (hosted-set "*LOCK-INSTANCES?*" t))
  (hosted-set "*BROWSING?*" t)
  (hosted-set "*TURNSTILE-SITE-KEY*" nil)
  (hosted-set "*DEPLOYMENTS?*" nil)
  (hosted-set "*TOLL-PROVIDER*" :test)
  (hosted-set "*DEPLOYMENT-PAYMENTS?*" nil)
  (dolist (flag '("*FREE-LAB?*" "*AUTHOR-KEYS?*" "*CLOSED-SOURCE?*"))
    (when (hosted-find flag :prompt-lab) (hosted-set flag nil)))
  (when (hosted-find "*BOOKS?*" :prompt-lab) (hosted-set "*BOOKS?*" t))
  (hosted-set "*MESSAGES-URL*" (or gate "http://transporter-room/llm/messages"))
  (when (and lab (hosted-find "*LAB-NAME*" :prompt-lab)) (hosted-set "*LAB-NAME*" lab))
  ;; the AUTHOR the session was opened for and the STANDING the front read
  ;; for them (Ruling 449): the gate answers no VM about a key, so the lab
  ;; answers this one key's standing from here -- its uploads, privacy and
  ;; caps as the author's rung allows.  Any other key named in the VM is
  ;; asked of the gate as before, and has none.  A lab without the switch
  ;; (an older image) skips it
  (when (and (stringp author) (= (length author) 24) (every (lambda (c) (digit-char-p c 16)) author)
             (member standing '("trusted" "monetizing") :test #'equal)
             (hosted-find "*ACTIVATION-AUTHOR*" :prompt-lab))
    (hosted-set "*ACTIVATION-AUTHOR*" (list author standing)))
  ;; MONETIZE :free (a trusted author): deploys through the front too, but
  ;; only open work that charges nothing -- no closed source, tolls as test
  ;; payments in the previews, the front refusing anything that charges
  (when (and (eq monetize :free) front id (hosted-find "*DEPLOY-FRONT*" :prompt-lab))
    (hosted-set "*DEPLOYMENTS?*" t)
    (when (hosted-find "*BOOKS?*" :prompt-lab) (hosted-set "*BOOKS?*" nil))
    (hosted-set "*DEPLOY-FRONT*" (list :url front :id id :token token)))
  (when (and monetize (not (eq monetize :free)) front id (hosted-find "*DEPLOY-FRONT*" :prompt-lab))
    (hosted-set "*DEPLOYMENTS?*" t)
    (when (hosted-find "*CLOSED-SOURCE?*" :prompt-lab) (hosted-set "*CLOSED-SOURCE?*" t))
    (hosted-set "*TOLL-PROVIDER*" :stripe)
    (hosted-set "*DEPLOYMENT-PAYMENTS?*" t)
    ;; the author's share for the community pot: the gate pours it into
    ;; the pot as each payment settles, so the Monetize slider is offered
    (when (hosted-find "*POT-PERCENT-LEAST*" :prompt-lab) (hosted-set "*POT-PERCENT-LEAST*" 0))
    (when (hosted-find "*BOOKS?*" :prompt-lab) (hosted-set "*BOOKS?*" nil))
    (hosted-set "*DEPLOY-FRONT*" (list :url front :id id :token token))))

(defun hosted-idle-door (req ent)
  "GET <prefix>/api/vm-idle: how long this private session's VM has been idle
(seconds since its last session was used, or since activation when none
was), how many sessions it holds and whether one is working -- what the
hangar reads to take an idle VM down.  The hangar asks at the VM's own
address; a request addressed by name came through a Transporter Chief,
from anyone, and finds nothing here (404)."
  (let ((host (or (net.aserve:header-slot-value req :host) "")))
    (unless (every (lambda (c) (or (digit-char-p c) (find c ".:[]"))) host)
      (return-from hosted-idle-door
        (net.aserve:with-http-response (req ent :response net.aserve:*response-not-found*)
          (net.aserve:with-http-body (req ent))))))
  (let* ((now (get-universal-time))
         (last (or *hosted-activated-at* now))
         (count 0) (busy nil))
    (maphash (lambda (id s)
               (declare (ignore id))
               (incf count)
               (setq last (max last (funcall (hosted-lab-symbol "SESSION-LAST-USED") s)))
               (when (funcall (hosted-lab-symbol "SESSION-BUSY?") s) (setq busy t)))
             (symbol-value (hosted-lab-symbol "*SESSIONS*")))
    (net.aserve:with-http-response (req ent :content-type "application/json")
      (net.aserve:with-http-body (req ent)
        (format net.html.generator:*html-stream* "{\"idle\": ~d, \"sessions\": ~d, \"busy\": ~:[false~;true~]}"
                (- now last) count busy)))))

(defun hosted-publish-session ()
  ;; the workspaces of the author's earlier sessions, on the disk they
  ;; carry from session to session: what of them the archive lacks goes
  ;; there, the rest is removed (a lab without the function skips it)
  (let ((reap (hosted-find "REAP-EARLIER-WORKSPACES!" :prompt-lab)))
    (when (and reap (fboundp reap))
      (handler-case
          (multiple-value-bind (count kib) (funcall reap)
            (format t "~&[hosted-init] the author's earlier workspaces: ~a removed (~a KiB)~%" (or count 0) (or kib 0)))
        (error (e) (format t "~&[hosted-init] the author's earlier workspaces were not removed: ~a~%" e)))))
  (funcall (hosted-lab-symbol "PUBLISH-PROMPT-LAB!"))
  (let ((sheet (hosted-find "PUBLISH-LAB-SHEET!" :prompt-lab)))
    (when (and sheet (fboundp sheet)) (funcall sheet)))
  (let ((path (format nil "~a/api/vm-idle" (symbol-value (hosted-lab-symbol "*URL-PREFIX*")))))
    (gwl:with-all-servers (server)
      (net.aserve:publish :path path :server server :function 'hosted-idle-door)))
  (format t "~&[hosted-init] hosted runtime up at ~a: a private session; gate ~a; lab ~a~@[; Monetize, deploying through ~a~]~%"
          (symbol-value (hosted-lab-symbol "*URL-PREFIX*"))
          (symbol-value (hosted-lab-symbol "*MESSAGES-URL*"))
          (symbol-value (hosted-lab-symbol "*LAB-NAME*"))
          (let ((front (hosted-find "*DEPLOY-FRONT*" :prompt-lab)))
            (and front (getf (symbol-value front) :url))))
  (finish-output)
  (with-open-file (out "/run/hosted/up" :direction :output :if-exists :supersede :if-does-not-exist :create)
    (write-line "up" out)))

(defun hosted-urandom-integer (octets)
  (or (ignore-errors
       (with-open-file (in "/dev/urandom" :element-type '(unsigned-byte 8))
         (let ((n 0)) (dotimes (i octets n) (setq n (+ (* n 256) (read-byte in)))))))
      (get-universal-time)))

(defun hosted-reseed ()
  "A clone shares the template's random states: every clone would mint the
same session ids.  Fresh states, stirred by the kernel's pool (which the
VM generation counter reseeds on restore)."
  (setq *random-state* (make-random-state t))
  (let ((iid (hosted-find "*IID-RANDOM-STATE*" :gwl)))
    (when (and iid (boundp iid)) (setf (symbol-value iid) (make-random-state t))))
  (dotimes (i (mod (hosted-urandom-integer 2) 4096)) (random 2)))

(defun hosted-activate! (&key gate lab lock ip gw epoch mode token id front monetize author standing open)
  "Activate a clone restored from the template's snapshot.  Hands the
guest's init its new address, clock and disk, and returns at once (the
address is about to move under the caller); a thread of its own waits for
the disk, then configures and publishes.  /run/hosted/up says when.
MODE :session makes it a private session's full lab behind TOKEN
(hosted-configure-session; ID, FRONT and MONETIZE for a session that
sells; AUTHOR and STANDING, the author and rung it was opened for);
otherwise a deployment's runtime."
  ;; a deployment that needs a door the runtime keeps shut names it (OPEN)
  (when open (hosted-close-doors! open))
  ;; the template's lisply secret is every clone's until now: this one's
  ;; becomes a fresh one nobody holds (the caller is already through)
  (let ((secret (hosted-find "*LISPLY-SECRET*" :gendl-lisply)))
    (when secret
      (setf (symbol-value secret) (format nil "~(~32,'0x~)" (hosted-urandom-integer 16)))))
  ;; written aside and renamed into place; the aside name has no type, or
  ;; rename-file would give the target its ".tmp" (merge-pathnames)
  (let ((tmp "/run/hosted/activating"))
    (with-open-file (out tmp :direction :output :if-exists :supersede :if-does-not-exist :create)
      (format out "EPOCH=~a~%IP=~a~%GW=~a~%" (or epoch "") (or ip "") (or gw "")))
    (rename-file tmp "/run/hosted/activate"))
  (bt:make-thread
   (lambda ()
     (handler-case
         (progn
           (loop repeat 300
                 until (or (probe-file "/run/hosted/mounted") (probe-file "/run/hosted/mount-failed"))
                 do (sleep 0.1))
           (if (probe-file "/run/hosted/mounted")
               ;; the guest's init set the clock before it mounted the disk: only now
               ;; does this clone's time say the present (the snapshot's moment before)
               (progn (setq *hosted-activated-at* (get-universal-time))
                      (hosted-reseed)
                      (if (eq mode :session)
                          (progn (hosted-configure-session gate lab token :front front :id id :monetize monetize
                                                           :author author :standing standing)
                                 (hosted-publish-session))
                          (progn (hosted-configure gate lab lock) (hosted-publish))))
               (format t "~&[hosted-init] activation: the deployment's disk did not mount~%")))
       (error (e) (format t "~&[hosted-init] activation failed: ~a~%" e))))
   :name "hosted activation")
  :activating)

(cond ((equal (hosted-arg "hosted.template") "1")
       (format t "~&[hosted-init] template ready: engine ~a, the lab loaded; waiting to be snapshotted and activated~%"
               (or (hosted-arg "hosted.engine") "gendl"))
       (finish-output))
      (t
       (hosted-configure (hosted-arg "hosted.gate") (hosted-arg "hosted.lab") (hosted-arg "hosted.lock"))
       (hosted-publish)))
