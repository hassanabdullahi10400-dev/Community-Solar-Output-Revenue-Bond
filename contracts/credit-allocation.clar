;; Credit Allocation Contract
;; Pro-rata allocation of credits to low-income subscribers

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-authorized (err u201))
(define-constant err-subscriber-not-found (err u202))
(define-constant err-invalid-amount (err u203))
(define-constant err-insufficient-balance (err u204))
(define-constant err-already-registered (err u205))
(define-constant err-not-eligible (err u206))
(define-constant err-pool-empty (err u207))

;; Data Variables
(define-data-var total-subscribers uint u0)
(define-data-var total-credits-distributed uint u0)
(define-data-var credit-pool uint u0)
(define-data-var low-income-threshold uint u50000)

;; Data Maps
(define-map subscribers
  { subscriber-id: uint }
  {
    wallet: principal,
    subscription-size: uint,
    is-low-income: bool,
    income-level: uint,
    credit-balance: uint,
    total-received: uint,
    registration-date: uint,
    active: bool
  }
)

(define-map subscriber-by-wallet
  { wallet: principal }
  { subscriber-id: uint }
)

(define-map credit-allocation-history
  { subscriber-id: uint, allocation-id: uint }
  {
    credits-allocated: uint,
    allocation-date: uint,
    generation-period: uint,
    rate: uint
  }
)

(define-map subscriber-allocation-count
  { subscriber-id: uint }
  { count: uint }
)

(define-map authorized-allocators
  { allocator: principal }
  { authorized: bool }
)

;; Public Functions

;; Register a new subscriber
(define-public (register-subscriber (subscription-size uint) (is-low-income bool) (income-level uint))
  (let
    (
      (new-subscriber-id (+ (var-get total-subscribers) u1))
      (existing-subscriber (map-get? subscriber-by-wallet { wallet: tx-sender }))
    )
    (asserts! (is-none existing-subscriber) err-already-registered)
    (asserts! (> subscription-size u0) err-invalid-amount)
    
    (if is-low-income
      (asserts! (<= income-level (var-get low-income-threshold)) err-not-eligible)
      true
    )
    
    (map-set subscribers
      { subscriber-id: new-subscriber-id }
      {
        wallet: tx-sender,
        subscription-size: subscription-size,
        is-low-income: is-low-income,
        income-level: income-level,
        credit-balance: u0,
        total-received: u0,
        registration-date: burn-block-height,
        active: true
      }
    )
    
    (map-set subscriber-by-wallet
      { wallet: tx-sender }
      { subscriber-id: new-subscriber-id }
    )
    
    (map-set subscriber-allocation-count
      { subscriber-id: new-subscriber-id }
      { count: u0 }
    )
    
    (var-set total-subscribers new-subscriber-id)
    (ok new-subscriber-id)
  )
)

;; Authorize an allocator
(define-public (authorize-allocator (allocator principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set authorized-allocators
      { allocator: allocator }
      { authorized: true }
    )
    (ok true)
  )
)

;; Add credits to pool
(define-public (add-to-credit-pool (amount uint))
  (begin
    (asserts! (is-authorized-allocator tx-sender) err-not-authorized)
    (asserts! (> amount u0) err-invalid-amount)
    
    (var-set credit-pool (+ (var-get credit-pool) amount))
    (ok (var-get credit-pool))
  )
)

;; Allocate credits to subscriber
(define-public (allocate-credits (subscriber-id uint) (credits uint) (generation-period uint) (rate uint))
  (let
    (
      (subscriber-info (unwrap! (get-subscriber-info subscriber-id) err-subscriber-not-found))
      (allocation-count-info (unwrap! (map-get? subscriber-allocation-count { subscriber-id: subscriber-id }) err-subscriber-not-found))
      (new-allocation-id (+ (get count allocation-count-info) u1))
      (pool-balance (var-get credit-pool))
    )
    (asserts! (is-authorized-allocator tx-sender) err-not-authorized)
    (asserts! (> credits u0) err-invalid-amount)
    (asserts! (get active subscriber-info) err-not-eligible)
    (asserts! (>= pool-balance credits) err-pool-empty)
    
    (map-set credit-allocation-history
      { subscriber-id: subscriber-id, allocation-id: new-allocation-id }
      {
        credits-allocated: credits,
        allocation-date: burn-block-height,
        generation-period: generation-period,
        rate: rate
      }
    )
    
    (map-set subscriber-allocation-count
      { subscriber-id: subscriber-id }
      { count: new-allocation-id }
    )
    
    (map-set subscribers
      { subscriber-id: subscriber-id }
      (merge subscriber-info {
        credit-balance: (+ (get credit-balance subscriber-info) credits),
        total-received: (+ (get total-received subscriber-info) credits)
      })
    )
    
    (var-set credit-pool (- pool-balance credits))
    (var-set total-credits-distributed (+ (var-get total-credits-distributed) credits))
    
    (ok new-allocation-id)
  )
)

;; Redeem credits
(define-public (redeem-credits (amount uint))
  (let
    (
      (subscriber-wallet-info (unwrap! (map-get? subscriber-by-wallet { wallet: tx-sender }) err-subscriber-not-found))
      (subscriber-id (get subscriber-id subscriber-wallet-info))
      (subscriber-info (unwrap! (get-subscriber-info subscriber-id) err-subscriber-not-found))
    )
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (>= (get credit-balance subscriber-info) amount) err-insufficient-balance)
    
    (map-set subscribers
      { subscriber-id: subscriber-id }
      (merge subscriber-info {
        credit-balance: (- (get credit-balance subscriber-info) amount)
      })
    )
    
    (ok amount)
  )
)

;; Update subscriber status
(define-public (update-subscriber-status (subscriber-id uint) (active bool))
  (let
    (
      (subscriber-info (unwrap! (get-subscriber-info subscriber-id) err-subscriber-not-found))
    )
    (asserts! (or (is-eq tx-sender contract-owner) (is-eq tx-sender (get wallet subscriber-info))) err-owner-only)
    
    (map-set subscribers
      { subscriber-id: subscriber-id }
      (merge subscriber-info { active: active })
    )
    (ok true)
  )
)

;; Update low-income threshold
(define-public (update-low-income-threshold (new-threshold uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set low-income-threshold new-threshold)
    (ok new-threshold)
  )
)

;; Read-only Functions

(define-read-only (get-subscriber-info (subscriber-id uint))
  (map-get? subscribers { subscriber-id: subscriber-id })
)

(define-read-only (get-subscriber-by-wallet (wallet principal))
  (map-get? subscriber-by-wallet { wallet: wallet })
)

(define-read-only (get-allocation-history (subscriber-id uint) (allocation-id uint))
  (map-get? credit-allocation-history { subscriber-id: subscriber-id, allocation-id: allocation-id })
)

(define-read-only (get-subscriber-allocation-count (subscriber-id uint))
  (map-get? subscriber-allocation-count { subscriber-id: subscriber-id })
)

(define-read-only (get-total-subscribers)
  (ok (var-get total-subscribers))
)

(define-read-only (get-total-credits-distributed)
  (ok (var-get total-credits-distributed))
)

(define-read-only (get-credit-pool-balance)
  (ok (var-get credit-pool))
)

(define-read-only (get-low-income-threshold)
  (ok (var-get low-income-threshold))
)

(define-read-only (is-authorized-allocator (allocator principal))
  (match (map-get? authorized-allocators { allocator: allocator })
    allocator-info (get authorized allocator-info)
    false
  )
)

(define-read-only (get-contract-owner)
  (ok contract-owner)
)

;; title: credit-allocation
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

