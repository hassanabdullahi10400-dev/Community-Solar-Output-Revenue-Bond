;; Coupon Distribution Contract
;; Automated coupon payouts based on net verified kWh and tariff rates

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u300))
(define-constant err-not-authorized (err u301))
(define-constant err-bondholder-not-found (err u302))
(define-constant err-invalid-amount (err u303))
(define-constant err-insufficient-funds (err u304))
(define-constant err-already-exists (err u305))
(define-constant err-payment-failed (err u306))
(define-constant err-invalid-parameters (err u307))

;; Data Variables
(define-data-var total-bondholders uint u0)
(define-data-var total-coupons-paid uint u0)
(define-data-var distribution-pool uint u0)
(define-data-var base-coupon-rate uint u500)

;; Data Maps
(define-map bondholders
  { bondholder-id: uint }
  {
    wallet: principal,
    bond-amount: uint,
    purchase-date: uint,
    maturity-date: uint,
    total-coupons-received: uint,
    last-payment-date: uint,
    active: bool
  }
)

(define-map bondholder-by-wallet
  { wallet: principal }
  { bondholder-id: uint }
)

(define-map coupon-payments
  { bondholder-id: uint, payment-id: uint }
  {
    amount: uint,
    payment-date: uint,
    kwh-basis: uint,
    tariff-rate: uint,
    generation-period: uint
  }
)

(define-map bondholder-payment-count
  { bondholder-id: uint }
  { count: uint }
)

(define-map authorized-distributors
  { distributor: principal }
  { authorized: bool }
)

(define-map generation-periods
  { period-id: uint }
  {
    start-block: uint,
    end-block: uint,
    total-kwh: uint,
    average-tariff: uint,
    processed: bool
  }
)

(define-data-var period-count uint u0)

;; Public Functions

;; Register a new bondholder
(define-public (register-bondholder (bond-amount uint) (maturity-date uint))
  (let
    (
      (new-bondholder-id (+ (var-get total-bondholders) u1))
      (existing-bondholder (map-get? bondholder-by-wallet { wallet: tx-sender }))
    )
    (asserts! (is-none existing-bondholder) err-already-exists)
    (asserts! (> bond-amount u0) err-invalid-amount)
    (asserts! (> maturity-date burn-block-height) err-invalid-parameters)
    
    (map-set bondholders
      { bondholder-id: new-bondholder-id }
      {
        wallet: tx-sender,
        bond-amount: bond-amount,
        purchase-date: burn-block-height,
        maturity-date: maturity-date,
        total-coupons-received: u0,
        last-payment-date: u0,
        active: true
      }
    )
    
    (map-set bondholder-by-wallet
      { wallet: tx-sender }
      { bondholder-id: new-bondholder-id }
    )
    
    (map-set bondholder-payment-count
      { bondholder-id: new-bondholder-id }
      { count: u0 }
    )
    
    (var-set total-bondholders new-bondholder-id)
    (ok new-bondholder-id)
  )
)

;; Authorize a distributor
(define-public (authorize-distributor (distributor principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set authorized-distributors
      { distributor: distributor }
      { authorized: true }
    )
    (ok true)
  )
)

;; Add funds to distribution pool
(define-public (add-to-distribution-pool (amount uint))
  (begin
    (asserts! (is-authorized-distributor tx-sender) err-not-authorized)
    (asserts! (> amount u0) err-invalid-amount)
    
    (var-set distribution-pool (+ (var-get distribution-pool) amount))
    (ok (var-get distribution-pool))
  )
)

;; Record generation period
(define-public (record-generation-period (start-block uint) (end-block uint) (total-kwh uint) (average-tariff uint))
  (let
    (
      (new-period-id (+ (var-get period-count) u1))
    )
    (asserts! (is-authorized-distributor tx-sender) err-not-authorized)
    (asserts! (< start-block end-block) err-invalid-parameters)
    (asserts! (> total-kwh u0) err-invalid-amount)
    (asserts! (> average-tariff u0) err-invalid-amount)
    
    (map-set generation-periods
      { period-id: new-period-id }
      {
        start-block: start-block,
        end-block: end-block,
        total-kwh: total-kwh,
        average-tariff: average-tariff,
        processed: false
      }
    )
    
    (var-set period-count new-period-id)
    (ok new-period-id)
  )
)

;; Distribute coupon payment
(define-public (distribute-coupon (bondholder-id uint) (kwh-basis uint) (tariff-rate uint) (generation-period uint))
  (let
    (
      (bondholder-info (unwrap! (get-bondholder-info bondholder-id) err-bondholder-not-found))
      (payment-count-info (unwrap! (map-get? bondholder-payment-count { bondholder-id: bondholder-id }) err-bondholder-not-found))
      (new-payment-id (+ (get count payment-count-info) u1))
      (pool-balance (var-get distribution-pool))
      (coupon-amount (calculate-coupon-amount (get bond-amount bondholder-info) kwh-basis tariff-rate))
    )
    (asserts! (is-authorized-distributor tx-sender) err-not-authorized)
    (asserts! (get active bondholder-info) err-invalid-parameters)
    (asserts! (> kwh-basis u0) err-invalid-amount)
    (asserts! (> tariff-rate u0) err-invalid-amount)
    (asserts! (>= pool-balance coupon-amount) err-insufficient-funds)
    (asserts! (<= burn-block-height (get maturity-date bondholder-info)) err-invalid-parameters)
    
    (map-set coupon-payments
      { bondholder-id: bondholder-id, payment-id: new-payment-id }
      {
        amount: coupon-amount,
        payment-date: burn-block-height,
        kwh-basis: kwh-basis,
        tariff-rate: tariff-rate,
        generation-period: generation-period
      }
    )
    
    (map-set bondholder-payment-count
      { bondholder-id: bondholder-id }
      { count: new-payment-id }
    )
    
    (map-set bondholders
      { bondholder-id: bondholder-id }
      (merge bondholder-info {
        total-coupons-received: (+ (get total-coupons-received bondholder-info) coupon-amount),
        last-payment-date: burn-block-height
      })
    )
    
    (var-set distribution-pool (- pool-balance coupon-amount))
    (var-set total-coupons-paid (+ (var-get total-coupons-paid) coupon-amount))
    
    (ok coupon-amount)
  )
)

;; Update bondholder status
(define-public (update-bondholder-status (bondholder-id uint) (active bool))
  (let
    (
      (bondholder-info (unwrap! (get-bondholder-info bondholder-id) err-bondholder-not-found))
    )
    (asserts! (or (is-eq tx-sender contract-owner) (is-eq tx-sender (get wallet bondholder-info))) err-owner-only)
    
    (map-set bondholders
      { bondholder-id: bondholder-id }
      (merge bondholder-info { active: active })
    )
    (ok true)
  )
)

;; Update base coupon rate
(define-public (update-base-coupon-rate (new-rate uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> new-rate u0) err-invalid-amount)
    (var-set base-coupon-rate new-rate)
    (ok new-rate)
  )
)

;; Private Functions

(define-private (calculate-coupon-amount (bond-amount uint) (kwh-basis uint) (tariff-rate uint))
  (let
    (
      (base-rate (var-get base-coupon-rate))
      (performance-factor (/ (* kwh-basis tariff-rate) u10000))
      (coupon (/ (* bond-amount (+ base-rate performance-factor)) u10000))
    )
    coupon
  )
)

;; Read-only Functions

(define-read-only (get-bondholder-info (bondholder-id uint))
  (map-get? bondholders { bondholder-id: bondholder-id })
)

(define-read-only (get-bondholder-by-wallet (wallet principal))
  (map-get? bondholder-by-wallet { wallet: wallet })
)

(define-read-only (get-coupon-payment (bondholder-id uint) (payment-id uint))
  (map-get? coupon-payments { bondholder-id: bondholder-id, payment-id: payment-id })
)

(define-read-only (get-bondholder-payment-count (bondholder-id uint))
  (map-get? bondholder-payment-count { bondholder-id: bondholder-id })
)

(define-read-only (get-generation-period (period-id uint))
  (map-get? generation-periods { period-id: period-id })
)

(define-read-only (get-total-bondholders)
  (ok (var-get total-bondholders))
)

(define-read-only (get-total-coupons-paid)
  (ok (var-get total-coupons-paid))
)

(define-read-only (get-distribution-pool-balance)
  (ok (var-get distribution-pool))
)

(define-read-only (get-base-coupon-rate)
  (ok (var-get base-coupon-rate))
)

(define-read-only (get-period-count)
  (ok (var-get period-count))
)

(define-read-only (is-authorized-distributor (distributor principal))
  (match (map-get? authorized-distributors { distributor: distributor })
    distributor-info (get authorized distributor-info)
    false
  )
)

(define-read-only (get-contract-owner)
  (ok contract-owner)
)

;; title: coupon-distribution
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

