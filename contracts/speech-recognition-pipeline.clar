
;; title: speech-recognition-pipeline
;; version: 1.0
;; summary: Smart contract for audio capture and speech recognition
;; description: Handles audio input processing, noise cancellation, speech recognition, and language detection

;; Constants for language support and configuration
(define-constant ERR_UNAUTHORIZED (err u1001))
(define-constant ERR_INVALID_LANGUAGE (err u1002))
(define-constant ERR_INVALID_AUDIO_FORMAT (err u1003))
(define-constant ERR_PROCESSING_FAILED (err u1004))
(define-constant ERR_USER_NOT_FOUND (err u1005))
(define-constant ERR_INVALID_SESSION (err u1006))
(define-constant ERR_SPEAKER_NOT_FOUND (err u1007))
(define-constant ERR_INVALID_CONFIG (err u1008))

;; Data variables for system configuration
(define-data-var admin principal tx-sender)
(define-data-var system-status bool true)
(define-data-var supported-languages-count uint u100)
(define-data-var default-language (string-ascii 10) "en-US")
(define-data-var model-version (string-ascii 20) "v1.0.0")
(define-data-var max-speakers uint u8)
(define-data-var max-session-length uint u1800) ;; 30 minutes in seconds
(define-data-var noise-reduction-level uint u7) ;; 1-10 scale
(define-data-var speaker-separation-enabled bool true)

;; User configuration and preferences
(define-map user-configs principal {
  preferred-language: (string-ascii 10),
  noise-cancellation: uint,
  auto-language-detection: bool,
  speaker-tracking: bool,
  active-session: (optional uint),
  last-activity: uint,
  registered-at: uint
})

;; Active sessions data
(define-map sessions uint {
  owner: principal,
  start-time: uint,
  last-activity: uint,
  languages-detected: (list 10 (string-ascii 10)),
  speaker-count: uint,
  status: (string-ascii 10)
})

;; Speaker profiles for voice recognition
(define-map speaker-profiles (tuple (session-id uint) (speaker-id uint)) {
  identifier: (string-ascii 50),
  language: (string-ascii 10),
  confidence: uint,
  speech-segments: uint
})

;; Language acoustic models reference
(define-map language-models (string-ascii 10) {
  model-path: (string-ascii 100),
  version: (string-ascii 20),
  accuracy: uint,
  last-updated: uint
})

;; Recognition results storage
(define-map recognition-results uint {
  session-id: uint,
  speaker-id: uint,
  timestamp: uint,
  text: (string-utf8 500),
  language: (string-ascii 10),
  confidence: uint,
  emotions: (list 5 (tuple (emotion (string-ascii 20)) (score uint))),
  processed: bool
})

;; Session counter for IDs
(define-data-var next-session-id uint u1)
(define-data-var next-result-id uint u1)

;; Initialize supported languages
(define-private (initialize-language-model (language (string-ascii 10)) (model-path (string-ascii 100)) (version (string-ascii 20)) (accuracy uint))
  (map-set language-models language {
    model-path: model-path,
    version: version,
    accuracy: accuracy,
    last-updated: burn-block-height
  })
)

;; Admin functions

;; Update system status
(define-public (set-system-status (new-status bool))
  (begin
    (asserts! (is-eq tx-sender (var-get admin)) ERR_UNAUTHORIZED)
    (ok (var-set system-status new-status))
  )
)

;; Update admin address
(define-public (set-admin (new-admin principal))
  (begin
    (asserts! (is-eq tx-sender (var-get admin)) ERR_UNAUTHORIZED)
    (ok (var-set admin new-admin))
  )
)

;; Add supported language
(define-public (add-language-model (language (string-ascii 10)) (model-path (string-ascii 100)) (version (string-ascii 20)) (accuracy uint))
  (begin
    (asserts! (is-eq tx-sender (var-get admin)) ERR_UNAUTHORIZED)
    (asserts! (is-system-active) ERR_PROCESSING_FAILED)
    (map-insert language-models language {
      model-path: model-path,
      version: version,
      accuracy: accuracy,
      last-updated: burn-block-height
    })
    (var-set supported-languages-count (+ (var-get supported-languages-count) u1))
    (ok true)
  )
)

;; User management functions

;; Register new user
(define-public (register-user (preferred-language (string-ascii 10)))
  (begin
    (asserts! (is-system-active) ERR_PROCESSING_FAILED)
    (asserts! (is-supported-language preferred-language) ERR_INVALID_LANGUAGE)
    (map-set user-configs tx-sender {
      preferred-language: preferred-language,
      noise-cancellation: (var-get noise-reduction-level),
      auto-language-detection: true,
      speaker-tracking: true,
      active-session: none,
      last-activity: burn-block-height,
      registered-at: burn-block-height
    })
    (ok true)
  )
)

;; Update user preferences
(define-public (update-user-config 
                 (preferred-language (string-ascii 10)) 
                 (noise-cancellation uint) 
                 (auto-language-detection bool) 
                 (speaker-tracking bool))
  (let (
    (user-exists (is-some (map-get? user-configs tx-sender)))
  )
    (begin
      (asserts! (is-system-active) ERR_PROCESSING_FAILED)
      (asserts! user-exists ERR_USER_NOT_FOUND)
      (asserts! (is-supported-language preferred-language) ERR_INVALID_LANGUAGE)
      (asserts! (<= noise-cancellation u10) ERR_INVALID_CONFIG)
      (map-set user-configs tx-sender {
        preferred-language: preferred-language,
        noise-cancellation: noise-cancellation,
        auto-language-detection: auto-language-detection,
        speaker-tracking: speaker-tracking,
        active-session: (get active-session (unwrap-panic (map-get? user-configs tx-sender))),
        last-activity: burn-block-height,
        registered-at: (get registered-at (unwrap-panic (map-get? user-configs tx-sender)))
      })
      (ok true)
    )
  )
)

;; Session management

;; Start new speech recognition session
(define-public (start-session)
  (let (
    (session-id (var-get next-session-id))
    (user-config (unwrap! (map-get? user-configs tx-sender) ERR_USER_NOT_FOUND))
  )
    (begin
      (asserts! (is-system-active) ERR_PROCESSING_FAILED)
      ;; Create new session
      (map-set sessions session-id {
        owner: tx-sender,
        start-time: burn-block-height,
        last-activity: burn-block-height,
        languages-detected: (list (get preferred-language user-config)),
        speaker-count: u1,
        status: "active"
      })
      
      ;; Update user's active session
      (map-set user-configs tx-sender {
        preferred-language: (get preferred-language user-config),
        noise-cancellation: (get noise-cancellation user-config),
        auto-language-detection: (get auto-language-detection user-config),
        speaker-tracking: (get speaker-tracking user-config),
        active-session: (some session-id),
        last-activity: burn-block-height,
        registered-at: (get registered-at user-config)
      })
      
      ;; Initialize primary speaker profile
      (map-set speaker-profiles (tuple (session-id session-id) (speaker-id u1)) {
        identifier: "primary",
        language: (get preferred-language user-config),
        confidence: u100,
        speech-segments: u0
      })
      
      ;; Increment session counter
      (var-set next-session-id (+ session-id u1))
      (ok session-id)
    )
  )
)

;; End active session
(define-public (end-session (session-id uint))
  (let (
    (session (unwrap! (map-get? sessions session-id) ERR_INVALID_SESSION))
    (user-config (unwrap! (map-get? user-configs tx-sender) ERR_USER_NOT_FOUND))
  )
    (begin
      (asserts! (is-system-active) ERR_PROCESSING_FAILED)
      (asserts! (is-eq tx-sender (get owner session)) ERR_UNAUTHORIZED)
      
      ;; Update session status
      (map-set sessions session-id (merge session {status: "completed"}))
      
      ;; Clear user's active session
      (map-set user-configs tx-sender (merge user-config {active-session: none}))
      
      (ok true)
    )
  )
)

;; Speech recognition functions

;; Process audio input and return recognized text
(define-public (process-audio-segment 
                 (session-id uint)
                 (audio-format (string-ascii 10)) 
                 (language (optional (string-ascii 10)))
                 (speaker-id (optional uint)))
  (let (
    (session (unwrap! (map-get? sessions session-id) ERR_INVALID_SESSION))
    (user-config (unwrap! (map-get? user-configs tx-sender) ERR_USER_NOT_FOUND))
    (target-language (default-to (get preferred-language user-config) language))
    (target-speaker-id (default-to u1 speaker-id))
    (result-id (var-get next-result-id))
  )
    (begin
      (asserts! (is-system-active) ERR_PROCESSING_FAILED)
      (asserts! (is-eq tx-sender (get owner session)) ERR_UNAUTHORIZED)
      (asserts! (is-eq (get status session) "active") ERR_INVALID_SESSION)
      (asserts! (is-valid-audio-format audio-format) ERR_INVALID_AUDIO_FORMAT)
      (asserts! (is-supported-language target-language) ERR_INVALID_LANGUAGE)
      
      ;; Update session activity
      (map-set sessions session-id (merge session {last-activity: burn-block-height}))
      
      ;; Simulate speech recognition
      (map-set recognition-results result-id {
        session-id: session-id,
        speaker-id: target-speaker-id,
        timestamp: burn-block-height,
        text: u"Sample recognized text from audio input",
        language: target-language,
        confidence: u95,
        emotions: (list 
          {emotion: "neutral", score: u70} 
          {emotion: "happy", score: u20} 
          {emotion: "serious", score: u10}),
        processed: true
      })
      
      ;; Update speaker profile
      (match (map-get? speaker-profiles (tuple (session-id session-id) (speaker-id target-speaker-id)))
        profile (map-set speaker-profiles 
                 (tuple (session-id session-id) (speaker-id target-speaker-id))
                 (merge profile {speech-segments: (+ (get speech-segments profile) u1)}))
        ;; Create new speaker profile if not exists
        (map-set speaker-profiles 
          (tuple (session-id session-id) (speaker-id target-speaker-id))
          {
            identifier: "speaker-profile",
            language: target-language,
            confidence: u80,
            speech-segments: u1
          })
      )
      
      ;; Increment result counter
      (var-set next-result-id (+ result-id u1))
      (ok result-id)
    )
  )
)

;; Get recognition result
(define-public (get-recognition-result (result-id uint))
  (let (
    (result (unwrap! (map-get? recognition-results result-id) ERR_PROCESSING_FAILED))
    (session (unwrap! (map-get? sessions (get session-id result)) ERR_INVALID_SESSION))
  )
    (begin
      (asserts! (is-system-active) ERR_PROCESSING_FAILED)
      (asserts! (is-eq tx-sender (get owner session)) ERR_UNAUTHORIZED)
      (ok result)
    )
  )
)

;; Detect language from audio sample
(define-public (detect-language (session-id uint))
  (let (
    (session (unwrap! (map-get? sessions session-id) ERR_INVALID_SESSION))
    (user-config (unwrap! (map-get? user-configs tx-sender) ERR_USER_NOT_FOUND))
  )
    (begin
      (asserts! (is-system-active) ERR_PROCESSING_FAILED)
      (asserts! (is-eq tx-sender (get owner session)) ERR_UNAUTHORIZED)
      (asserts! (get auto-language-detection user-config) ERR_UNAUTHORIZED)
      ;; Simulated language detection result
      (ok "fr-FR")
    )
  )
)

;; Add a new speaker to the current session
(define-public (add-speaker (session-id uint) (identifier (string-ascii 50)) (language (string-ascii 10)))
  (let (
    (session (unwrap! (map-get? sessions session-id) ERR_INVALID_SESSION))
    (new-speaker-id (+ (get speaker-count session) u1))
  )
    (begin
      (asserts! (is-system-active) ERR_PROCESSING_FAILED)
      (asserts! (is-eq tx-sender (get owner session)) ERR_UNAUTHORIZED)
      (asserts! (is-eq (get status session) "active") ERR_INVALID_SESSION)
      (asserts! (<= new-speaker-id (var-get max-speakers)) ERR_INVALID_CONFIG)
      (asserts! (is-supported-language language) ERR_INVALID_LANGUAGE)
      
      ;; Add new speaker profile
      (map-set speaker-profiles (tuple (session-id session-id) (speaker-id new-speaker-id)) {
        identifier: identifier,
        language: language,
        confidence: u80,
        speech-segments: u0
      })
      
      ;; Update session
      (map-set sessions session-id (merge session {
        speaker-count: new-speaker-id,
        last-activity: burn-block-height
      }))
      
      (ok new-speaker-id)
    )
  )
)

;; Read only helper functions

;; Check if system is active
(define-read-only (is-system-active)
  (var-get system-status)
)

;; Check if language is supported
(define-read-only (is-supported-language (language (string-ascii 10)))
  (is-some (map-get? language-models language))
)

;; Check if audio format is valid
(define-read-only (is-valid-audio-format (format (string-ascii 10)))
  (or (is-eq format "wav") (is-eq format "mp3") (is-eq format "ogg") (is-eq format "flac"))
)

;; Get user configuration
(define-read-only (get-user-config (user principal))
  (map-get? user-configs user)
)

;; Get session details
(define-read-only (get-session-details (session-id uint))
  (map-get? sessions session-id)
)

;; Get session speakers
(define-read-only (get-session-speaker (session-id uint) (speaker-id uint))
  (map-get? speaker-profiles (tuple (session-id session-id) (speaker-id speaker-id)))
)

;; Get available language models
(define-read-only (get-language-model (language (string-ascii 10)))
  (map-get? language-models language)
)

;; Get supported language count
(define-read-only (get-supported-language-count)
  (var-get supported-languages-count)
)

