;; title: crash-cart-coordinator
;; version: 1.0.0
;; summary: Exchange cart medications, check expiration dates, verify quantities, seal carts, and ensure emergency readiness
;; description: Emergency preparedness platform for rotating crash cart medications, checking expiration, and ensuring code readiness

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-status (err u103))
(define-constant err-expired-medication (err u104))
(define-constant err-already-exists (err u105))
(define-constant err-invalid-input (err u106))
(define-constant err-seal-broken (err u107))
(define-constant err-incomplete-exchange (err u108))

;; Cart status constants
(define-constant status-ready u1)
(define-constant status-needs-exchange u2)
(define-constant status-in-exchange u3)
(define-constant status-out-of-service u4)
(define-constant status-deployed u5)

;; Medication classification
(define-constant class-standard u1)
(define-constant class-controlled u2)
(define-constant class-high-alert u3)
(define-constant class-refrigerated u4)

;; Data Variables
(define-data-var cart-nonce uint u0)
(define-data-var medication-nonce uint u0)
(define-data-var exchange-nonce uint u0)
(define-data-var code-event-nonce uint u0)

;; Data Maps

;; Crash Carts: Core cart information
(define-map crash-carts
  uint
  {
    cart-identifier: (string-ascii 30),
    location: (string-ascii 100),
    status: uint,
    current-seal: (string-ascii 30),
    seal-applied-at: uint,
    seal-applied-by: principal,
    last-exchange: uint,
    next-exchange-due: uint,
    is-active: bool
  }
)

;; Medications: Master medication records
(define-map medications
  uint
  {
    name: (string-ascii 100),
    ndc-code: (string-ascii 20),
    lot-number: (string-ascii 30),
    expiration-block: uint,
    manufacturer: (string-ascii 50),
    classification: uint,
    standard-quantity: uint
  }
)

;; Cart Contents: Links carts to medications
(define-map cart-contents
  { cart-id: uint, medication-id: uint }
  {
    quantity: uint,
    added-at: uint,
    added-by: principal,
    verified: bool,
    verified-by: (optional principal)
  }
)

;; Exchange Records: Cart exchange documentation
(define-map exchange-records
  uint
  {
    cart-id: uint,
    exchange-type: (string-ascii 30),
    performed-by: principal,
    performed-at: uint,
    verified-by: (optional principal),
    verified-at: (optional uint),
    old-seal: (string-ascii 30),
    new-seal: (string-ascii 30),
    medications-checked: uint,
    medications-replaced: uint,
    notes: (string-ascii 200)
  }
)

;; Code Events: Emergency cart deployment
(define-map code-events
  uint
  {
    cart-id: uint,
    event-location: (string-ascii 100),
    deployed-at: uint,
    deployed-by: principal,
    returned-at: (optional uint),
    medications-used: uint,
    restocked: bool,
    event-notes: (string-ascii 200)
  }
)

;; Expiration Alerts: Track medications approaching expiration
(define-map expiration-alerts
  { cart-id: uint, medication-id: uint }
  {
    alert-level: uint,
    flagged-at: uint,
    acknowledged: bool,
    acknowledged-by: (optional principal)
  }
)

;; Verification Queue: Pending pharmacist verifications
(define-map verification-queue
  { cart-id: uint, exchange-id: uint }
  {
    queued-at: uint,
    priority: uint,
    completed: bool
  }
)

;; Public Functions

;; Register a new crash cart
(define-public (register-cart
  (cart-identifier (string-ascii 30))
  (location (string-ascii 100)))
  (let
    (
      (cart-id (+ (var-get cart-nonce) u1))
    )
    (asserts! (> (len cart-identifier) u0) err-invalid-input)
    (asserts! (> (len location) u0) err-invalid-input)
    
    (map-set crash-carts cart-id {
      cart-identifier: cart-identifier,
      location: location,
      status: status-needs-exchange,
      current-seal: "",
      seal-applied-at: u0,
      seal-applied-by: tx-sender,
      last-exchange: u0,
      next-exchange-due: (+ block-height u4320),
      is-active: true
    })
    
    (var-set cart-nonce cart-id)
    (ok cart-id)
  )
)

;; Update cart status
(define-public (update-cart-status (cart-id uint) (new-status uint))
  (let
    (
      (cart (unwrap! (map-get? crash-carts cart-id) err-not-found))
    )
    (asserts! (and (>= new-status status-ready) (<= new-status status-deployed)) err-invalid-status)
    
    (map-set crash-carts cart-id
      (merge cart { status: new-status })
    )
    (ok true)
  )
)

;; Register a medication
(define-public (register-medication
  (name (string-ascii 100))
  (ndc-code (string-ascii 20))
  (lot-number (string-ascii 30))
  (expiration-block uint)
  (manufacturer (string-ascii 50))
  (classification uint)
  (standard-quantity uint))
  (let
    (
      (medication-id (+ (var-get medication-nonce) u1))
    )
    (asserts! (> (len name) u0) err-invalid-input)
    (asserts! (> (len ndc-code) u0) err-invalid-input)
    (asserts! (> expiration-block block-height) err-invalid-input)
    (asserts! (and (>= classification class-standard) (<= classification class-refrigerated)) err-invalid-input)
    
    (map-set medications medication-id {
      name: name,
      ndc-code: ndc-code,
      lot-number: lot-number,
      expiration-block: expiration-block,
      manufacturer: manufacturer,
      classification: classification,
      standard-quantity: standard-quantity
    })
    
    (var-set medication-nonce medication-id)
    (ok medication-id)
  )
)

;; Add medication to cart
(define-public (add-medication-to-cart
  (cart-id uint)
  (medication-id uint)
  (quantity uint))
  (let
    (
      (cart (unwrap! (map-get? crash-carts cart-id) err-not-found))
      (medication (unwrap! (map-get? medications medication-id) err-not-found))
    )
    (asserts! (get is-active cart) err-invalid-status)
    (asserts! (> quantity u0) err-invalid-input)
    (asserts! (> (get expiration-block medication) block-height) err-expired-medication)
    
    (map-set cart-contents
      { cart-id: cart-id, medication-id: medication-id }
      {
        quantity: quantity,
        added-at: block-height,
        added-by: tx-sender,
        verified: false,
        verified-by: none
      }
    )
    (ok true)
  )
)

;; Verify cart contents (pharmacist)
(define-public (verify-cart-contents (cart-id uint) (medication-id uint))
  (let
    (
      (cart (unwrap! (map-get? crash-carts cart-id) err-not-found))
      (contents (unwrap! (map-get? cart-contents { cart-id: cart-id, medication-id: medication-id }) err-not-found))
    )
    (asserts! (not (get verified contents)) err-invalid-status)
    
    (map-set cart-contents
      { cart-id: cart-id, medication-id: medication-id }
      (merge contents {
        verified: true,
        verified-by: (some tx-sender)
      })
    )
    (ok true)
  )
)

;; Initiate cart exchange
(define-public (initiate-exchange
  (cart-id uint)
  (exchange-type (string-ascii 30))
  (old-seal (string-ascii 30)))
  (let
    (
      (cart (unwrap! (map-get? crash-carts cart-id) err-not-found))
      (exchange-id (+ (var-get exchange-nonce) u1))
    )
    (asserts! (get is-active cart) err-invalid-status)
    (asserts! (is-eq (get current-seal cart) old-seal) err-seal-broken)
    
    (map-set crash-carts cart-id
      (merge cart { status: status-in-exchange })
    )
    
    (map-set exchange-records exchange-id {
      cart-id: cart-id,
      exchange-type: exchange-type,
      performed-by: tx-sender,
      performed-at: block-height,
      verified-by: none,
      verified-at: none,
      old-seal: old-seal,
      new-seal: "",
      medications-checked: u0,
      medications-replaced: u0,
      notes: ""
    })
    
    (var-set exchange-nonce exchange-id)
    (ok exchange-id)
  )
)

;; Complete cart exchange and apply seal
(define-public (complete-exchange
  (exchange-id uint)
  (new-seal (string-ascii 30))
  (medications-checked uint)
  (medications-replaced uint)
  (notes (string-ascii 200)))
  (let
    (
      (exchange (unwrap! (map-get? exchange-records exchange-id) err-not-found))
      (cart (unwrap! (map-get? crash-carts (get cart-id exchange)) err-not-found))
    )
    (asserts! (is-eq (get performed-by exchange) tx-sender) err-unauthorized)
    (asserts! (> (len new-seal) u0) err-invalid-input)
    (asserts! (> medications-checked u0) err-incomplete-exchange)
    
    (map-set exchange-records exchange-id
      (merge exchange {
        new-seal: new-seal,
        medications-checked: medications-checked,
        medications-replaced: medications-replaced,
        notes: notes
      })
    )
    
    (map-set crash-carts (get cart-id exchange)
      (merge cart {
        status: status-ready,
        current-seal: new-seal,
        seal-applied-at: block-height,
        seal-applied-by: tx-sender,
        last-exchange: block-height,
        next-exchange-due: (+ block-height u4320)
      })
    )
    
    (map-set verification-queue
      { cart-id: (get cart-id exchange), exchange-id: exchange-id }
      {
        queued-at: block-height,
        priority: u1,
        completed: false
      }
    )
    (ok true)
  )
)

;; Pharmacist verification of exchange
(define-public (pharmacist-verify-exchange (exchange-id uint))
  (let
    (
      (exchange (unwrap! (map-get? exchange-records exchange-id) err-not-found))
      (cart (unwrap! (map-get? crash-carts (get cart-id exchange)) err-not-found))
    )
    (asserts! (is-none (get verified-by exchange)) err-invalid-status)
    
    (map-set exchange-records exchange-id
      (merge exchange {
        verified-by: (some tx-sender),
        verified-at: (some block-height)
      })
    )
    
    (map-set verification-queue
      { cart-id: (get cart-id exchange), exchange-id: exchange-id }
      (merge (default-to 
        { queued-at: block-height, priority: u1, completed: false }
        (map-get? verification-queue { cart-id: (get cart-id exchange), exchange-id: exchange-id }))
        { completed: true }
      )
    )
    (ok true)
  )
)

;; Check for expiring medications
(define-public (flag-expiring-medication
  (cart-id uint)
  (medication-id uint)
  (alert-level uint))
  (let
    (
      (cart (unwrap! (map-get? crash-carts cart-id) err-not-found))
      (medication (unwrap! (map-get? medications medication-id) err-not-found))
      (contents (unwrap! (map-get? cart-contents { cart-id: cart-id, medication-id: medication-id }) err-not-found))
    )
    (asserts! (< block-height (get expiration-block medication)) err-expired-medication)
    
    (map-set expiration-alerts
      { cart-id: cart-id, medication-id: medication-id }
      {
        alert-level: alert-level,
        flagged-at: block-height,
        acknowledged: false,
        acknowledged-by: none
      }
    )
    (ok true)
  )
)

;; Acknowledge expiration alert
(define-public (acknowledge-alert (cart-id uint) (medication-id uint))
  (let
    (
      (alert (unwrap! (map-get? expiration-alerts { cart-id: cart-id, medication-id: medication-id }) err-not-found))
    )
    (map-set expiration-alerts
      { cart-id: cart-id, medication-id: medication-id }
      (merge alert {
        acknowledged: true,
        acknowledged-by: (some tx-sender)
      })
    )
    (ok true)
  )
)

;; Deploy cart to code event
(define-public (deploy-to-code
  (cart-id uint)
  (event-location (string-ascii 100)))
  (let
    (
      (cart (unwrap! (map-get? crash-carts cart-id) err-not-found))
      (code-id (+ (var-get code-event-nonce) u1))
    )
    (asserts! (is-eq (get status cart) status-ready) err-invalid-status)
    (asserts! (> (len event-location) u0) err-invalid-input)
    
    (map-set crash-carts cart-id
      (merge cart { status: status-deployed })
    )
    
    (map-set code-events code-id {
      cart-id: cart-id,
      event-location: event-location,
      deployed-at: block-height,
      deployed-by: tx-sender,
      returned-at: none,
      medications-used: u0,
      restocked: false,
      event-notes: ""
    })
    
    (var-set code-event-nonce code-id)
    (ok code-id)
  )
)

;; Return cart from code and document usage
(define-public (return-from-code
  (code-id uint)
  (medications-used uint)
  (event-notes (string-ascii 200)))
  (let
    (
      (code-event (unwrap! (map-get? code-events code-id) err-not-found))
      (cart (unwrap! (map-get? crash-carts (get cart-id code-event)) err-not-found))
    )
    (asserts! (is-eq (get status cart) status-deployed) err-invalid-status)
    
    (map-set code-events code-id
      (merge code-event {
        returned-at: (some block-height),
        medications-used: medications-used,
        event-notes: event-notes
      })
    )
    
    (map-set crash-carts (get cart-id code-event)
      (merge cart { status: status-needs-exchange })
    )
    (ok true)
  )
)

;; Mark cart as restocked after code
(define-public (mark-restocked (code-id uint))
  (let
    (
      (code-event (unwrap! (map-get? code-events code-id) err-not-found))
    )
    (asserts! (is-some (get returned-at code-event)) err-invalid-status)
    
    (map-set code-events code-id
      (merge code-event { restocked: true })
    )
    (ok true)
  )
)

;; Read-Only Functions

;; Get cart details
(define-read-only (get-cart (cart-id uint))
  (ok (map-get? crash-carts cart-id))
)

;; Get medication details
(define-read-only (get-medication (medication-id uint))
  (ok (map-get? medications medication-id))
)

;; Get cart contents
(define-read-only (get-cart-contents (cart-id uint) (medication-id uint))
  (ok (map-get? cart-contents { cart-id: cart-id, medication-id: medication-id }))
)

;; Get exchange record
(define-read-only (get-exchange (exchange-id uint))
  (ok (map-get? exchange-records exchange-id))
)

;; Get code event
(define-read-only (get-code-event (code-id uint))
  (ok (map-get? code-events code-id))
)

;; Get expiration alert
(define-read-only (get-alert (cart-id uint) (medication-id uint))
  (ok (map-get? expiration-alerts { cart-id: cart-id, medication-id: medication-id }))
)

;; Get verification queue status
(define-read-only (get-verification-status (cart-id uint) (exchange-id uint))
  (ok (map-get? verification-queue { cart-id: cart-id, exchange-id: exchange-id }))
)

;; Check if medication is expired
(define-read-only (is-medication-expired (medication-id uint))
  (match (map-get? medications medication-id)
    medication (ok (>= block-height (get expiration-block medication)))
    err-not-found
  )
)

;; Get cart readiness status
(define-read-only (get-cart-readiness (cart-id uint))
  (match (map-get? crash-carts cart-id)
    cart (ok {
      ready: (is-eq (get status cart) status-ready),
      sealed: (> (len (get current-seal cart)) u0),
      exchange-due: (>= block-height (get next-exchange-due cart))
    })
    err-not-found
  )
)

;; Get current nonces
(define-read-only (get-nonces)
  (ok {
    carts: (var-get cart-nonce),
    medications: (var-get medication-nonce),
    exchanges: (var-get exchange-nonce),
    code-events: (var-get code-event-nonce)
  })
)
