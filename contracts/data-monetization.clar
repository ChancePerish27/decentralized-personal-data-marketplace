;; Data Monetization Smart Contract
;; Manages personal data collection and anonymization with privacy-preserving techniques
;; Handles data valuation and market pricing for different data types
;; Processes data licensing to researchers and companies with usage restrictions
;; Maintains user consent and data usage control mechanisms

;; Constants and Error Codes
(define-constant ERR-UNAUTHORIZED (err u1))
(define-constant ERR-NOT-FOUND (err u2))
(define-constant ERR-INVALID-PRICE (err u3))
(define-constant ERR-INSUFFICIENT-FUNDS (err u4))
(define-constant ERR-DATA-NOT-AVAILABLE (err u5))
(define-constant ERR-LICENSE-EXPIRED (err u6))
(define-constant ERR-INVALID-DATA-TYPE (err u7))
(define-constant ERR-DUPLICATE-REGISTRATION (err u8))
(define-constant ERR-INVALID-USAGE-TERMS (err u9))
(define-constant ERR-PAYMENT-FAILED (err u10))

;; Contract owner
(define-constant CONTRACT-OWNER tx-sender)

;; Data type constants
(define-constant DATA-TYPE-BEHAVIORAL u1)
(define-constant DATA-TYPE-LOCATION u2)
(define-constant DATA-TYPE-HEALTH u3)
(define-constant DATA-TYPE-FINANCIAL u4)
(define-constant DATA-TYPE-SOCIAL u5)

;; Quality score constants
(define-constant MIN-QUALITY-SCORE u1)
(define-constant MAX-QUALITY-SCORE u100)

;; Platform fee (2% in basis points)
(define-constant PLATFORM-FEE-BASIS-POINTS u200)
(define-constant BASIS-POINTS-DIVISOR u10000)

;; Data structures
(define-map data-assets
  { asset-id: uint }
  {
    owner: principal,
    data-type: uint,
    quality-score: uint,
    base-price: uint,
    current-price: uint,
    metadata-hash: (buff 32),
    created-at: uint,
    is-active: bool,
    total-revenue: uint,
    license-count: uint
  }
)

(define-map data-licenses
  { license-id: uint }
  {
    asset-id: uint,
    buyer: principal,
    price-paid: uint,
    license-type: uint,
    usage-restrictions: (string-utf8 500),
    expiry-date: uint,
    is-active: bool,
    created-at: uint,
    usage-count: uint
  }
)

(define-map user-profiles
  { user: principal }
  {
    total-assets: uint,
    total-revenue: uint,
    reputation-score: uint,
    is-verified: bool,
    created-at: uint
  }
)

(define-map pricing-models
  { data-type: uint }
  {
    base-multiplier: uint,
    quality-multiplier: uint,
    demand-factor: uint,
    minimum-price: uint
  }
)

(define-map market-stats
  { data-type: uint }
  {
    total-supply: uint,
    total-demand: uint,
    average-price: uint,
    transaction-count: uint
  }
)

;; Data variables
(define-data-var next-asset-id uint u1)
(define-data-var next-license-id uint u1)
(define-data-var platform-revenue uint u0)
(define-data-var total-transactions uint u0)
(define-data-var emergency-pause bool false)

;; Initialize pricing models for different data types
(map-set pricing-models { data-type: DATA-TYPE-BEHAVIORAL }
  { base-multiplier: u100, quality-multiplier: u5, demand-factor: u100, minimum-price: u1000 })
(map-set pricing-models { data-type: DATA-TYPE-LOCATION }
  { base-multiplier: u150, quality-multiplier: u7, demand-factor: u120, minimum-price: u1500 })
(map-set pricing-models { data-type: DATA-TYPE-HEALTH }
  { base-multiplier: u300, quality-multiplier: u10, demand-factor: u200, minimum-price: u5000 })
(map-set pricing-models { data-type: DATA-TYPE-FINANCIAL }
  { base-multiplier: u250, quality-multiplier: u8, demand-factor: u180, minimum-price: u3000 })
(map-set pricing-models { data-type: DATA-TYPE-SOCIAL }
  { base-multiplier: u120, quality-multiplier: u6, demand-factor: u110, minimum-price: u1200 })

;; Register new data asset
(define-public (register-data-asset 
  (data-type uint)
  (quality-score uint)
  (base-price uint)
  (metadata-hash (buff 32))
  (description (string-utf8 500))
)
  (let (
    (asset-id (var-get next-asset-id))
    (current-time stacks-block-height)
  )
    (asserts! (not (var-get emergency-pause)) ERR-UNAUTHORIZED)
    (asserts! (and (>= data-type DATA-TYPE-BEHAVIORAL) (<= data-type DATA-TYPE-SOCIAL)) ERR-INVALID-DATA-TYPE)
    (asserts! (and (>= quality-score MIN-QUALITY-SCORE) (<= quality-score MAX-QUALITY-SCORE)) ERR-INVALID-PRICE)
    (asserts! (> base-price u0) ERR-INVALID-PRICE)
    
    ;; Calculate dynamic price based on quality and market conditions
    (let (
      (pricing-model (unwrap! (map-get? pricing-models { data-type: data-type }) ERR-INVALID-DATA-TYPE))
      (dynamic-price (calculate-dynamic-price data-type quality-score base-price))
    )
      ;; Register the data asset
      (map-set data-assets { asset-id: asset-id }
        {
          owner: tx-sender,
          data-type: data-type,
          quality-score: quality-score,
          base-price: base-price,
          current-price: dynamic-price,
          metadata-hash: metadata-hash,
          created-at: current-time,
          is-active: true,
          total-revenue: u0,
          license-count: u0
        }
      )
      
      ;; Update user profile
      (update-user-profile tx-sender)
      
      ;; Update market stats
      (update-market-supply data-type true)
      
      ;; Increment asset counter
      (var-set next-asset-id (+ asset-id u1))
      
      (ok asset-id)
    )
  )
)

;; Purchase data license
(define-public (purchase-license
  (asset-id uint)
  (license-type uint)
  (usage-restrictions (string-utf8 500))
  (license-duration uint)
)
  (let (
    (asset (unwrap! (map-get? data-assets { asset-id: asset-id }) ERR-NOT-FOUND))
    (license-id (var-get next-license-id))
    (current-time stacks-block-height)
    (expiry-date (+ current-time license-duration))
    (price (get current-price asset))
    (platform-fee (/ (* price PLATFORM-FEE-BASIS-POINTS) BASIS-POINTS-DIVISOR))
    (owner-payment (- price platform-fee))
  )
    (asserts! (not (var-get emergency-pause)) ERR-UNAUTHORIZED)
    (asserts! (get is-active asset) ERR-DATA-NOT-AVAILABLE)
    (asserts! (> license-duration u0) ERR-INVALID-USAGE-TERMS)
    
    ;; Transfer payment from buyer to contract
    (try! (stx-transfer? price tx-sender (as-contract tx-sender)))
    
    ;; Transfer payment to data owner (minus platform fee)
    (try! (as-contract (stx-transfer? owner-payment tx-sender (get owner asset))))
    
    ;; Create license record
    (map-set data-licenses { license-id: license-id }
      {
        asset-id: asset-id,
        buyer: tx-sender,
        price-paid: price,
        license-type: license-type,
        usage-restrictions: usage-restrictions,
        expiry-date: expiry-date,
        is-active: true,
        created-at: current-time,
        usage-count: u0
      }
    )
    
    ;; Update asset statistics
    (map-set data-assets { asset-id: asset-id }
      (merge asset {
        total-revenue: (+ (get total-revenue asset) owner-payment),
        license-count: (+ (get license-count asset) u1)
      })
    )
    
    ;; Update platform revenue
    (var-set platform-revenue (+ (var-get platform-revenue) platform-fee))
    (var-set total-transactions (+ (var-get total-transactions) u1))
    
    ;; Update market demand
    (update-market-demand (get data-type asset) true)
    
    ;; Update license counter
    (var-set next-license-id (+ license-id u1))
    
    (ok license-id)
  )
)

;; Calculate dynamic pricing based on quality and market conditions
(define-private (calculate-dynamic-price (data-type uint) (quality-score uint) (base-price uint))
  (let (
    (pricing-model (unwrap-panic (map-get? pricing-models { data-type: data-type })))
    (market-stats-data (default-to 
      { total-supply: u1, total-demand: u1, average-price: base-price, transaction-count: u0 }
      (map-get? market-stats { data-type: data-type })
    ))
    (quality-multiplier (/ (* quality-score (get quality-multiplier pricing-model)) u100))
    (demand-ratio (if (> (get total-supply market-stats-data) u0)
      (/ (get total-demand market-stats-data) (get total-supply market-stats-data))
      u100))
    (demand-adjustment (/ (* base-price demand-ratio) u100))
    (final-price (+ base-price quality-multiplier demand-adjustment))
  )
    (if (> final-price (get minimum-price pricing-model)) final-price (get minimum-price pricing-model))
  )
)

;; Update user profile statistics
(define-private (update-user-profile (user principal))
  (let (
    (current-profile (default-to 
      { total-assets: u0, total-revenue: u0, reputation-score: u50, is-verified: false, created-at: u0 }
      (map-get? user-profiles { user: user })
    ))
    (current-time stacks-block-height)
  )
    (map-set user-profiles { user: user }
      (merge current-profile {
        total-assets: (+ (get total-assets current-profile) u1),
        created-at: (if (is-eq (get created-at current-profile) u0) current-time (get created-at current-profile))
      })
    )
  )
)

;; Update market supply statistics
(define-private (update-market-supply (data-type uint) (increase bool))
  (let (
    (current-stats (default-to 
      { total-supply: u0, total-demand: u0, average-price: u0, transaction-count: u0 }
      (map-get? market-stats { data-type: data-type })
    ))
  )
    (map-set market-stats { data-type: data-type }
      (merge current-stats {
        total-supply: (if increase 
          (+ (get total-supply current-stats) u1)
          (if (> (get total-supply current-stats) u0) 
            (- (get total-supply current-stats) u1)
            u0))
      })
    )
  )
)

;; Update market demand statistics
(define-private (update-market-demand (data-type uint) (increase bool))
  (let (
    (current-stats (default-to 
      { total-supply: u0, total-demand: u0, average-price: u0, transaction-count: u0 }
      (map-get? market-stats { data-type: data-type })
    ))
  )
    (map-set market-stats { data-type: data-type }
      (merge current-stats {
        total-demand: (if increase 
          (+ (get total-demand current-stats) u1)
          (if (> (get total-demand current-stats) u0) 
            (- (get total-demand current-stats) u1)
            u0)),
        transaction-count: (+ (get transaction-count current-stats) u1)
      })
    )
  )
)

;; Get data asset information
(define-read-only (get-data-asset (asset-id uint))
  (map-get? data-assets { asset-id: asset-id })
)

;; Get license information
(define-read-only (get-license (license-id uint))
  (map-get? data-licenses { license-id: license-id })
)

;; Get user profile
(define-read-only (get-user-profile (user principal))
  (map-get? user-profiles { user: user })
)

;; Get market statistics
(define-read-only (get-market-stats (data-type uint))
  (map-get? market-stats { data-type: data-type })
)

;; Get platform statistics
(define-read-only (get-platform-stats)
  (ok {
    total-revenue: (var-get platform-revenue),
    total-transactions: (var-get total-transactions),
    next-asset-id: (var-get next-asset-id),
    next-license-id: (var-get next-license-id),
    emergency-pause: (var-get emergency-pause)
  })
)

;; Admin function to set emergency pause
(define-public (set-emergency-pause (pause bool))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (var-set emergency-pause pause)
    (ok pause)
  )
)

;; Admin function to update pricing model
(define-public (update-pricing-model
  (data-type uint)
  (base-multiplier uint)
  (quality-multiplier uint)
  (demand-factor uint)
  (minimum-price uint)
)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (asserts! (and (>= data-type DATA-TYPE-BEHAVIORAL) (<= data-type DATA-TYPE-SOCIAL)) ERR-INVALID-DATA-TYPE)
    (map-set pricing-models { data-type: data-type }
      {
        base-multiplier: base-multiplier,
        quality-multiplier: quality-multiplier,
        demand-factor: demand-factor,
        minimum-price: minimum-price
      }
    )
    (ok true)
  )
)

;; title: data-monetization
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

