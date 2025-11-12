;; Generation Oracle Contract
;; Manages metered kWh from third-party verifiers (Green-e, utility) per array

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-array-not-found (err u102))
(define-constant err-invalid-data (err u103))
(define-constant err-already-exists (err u104))
(define-constant err-verifier-not-found (err u105))

;; Data Variables
(define-data-var total-arrays uint u0)
(define-data-var total-generation uint u0)

;; Data Maps
(define-map solar-arrays
  { array-id: uint }
  {
    location: (string-ascii 100),
    capacity-kwh: uint,
    installation-date: uint,
    operator: principal,
    total-generated: uint,
    last-updated: uint,
    active: bool
  }
)

(define-map generation-records
  { array-id: uint, record-id: uint }
  {
    kwh-generated: uint,
    verification-date: uint,
    verifier: principal,
    tariff-rate: uint,
    verified: bool
  }
)

(define-map array-record-count
  { array-id: uint }
  { count: uint }
)

(define-map authorized-verifiers
  { verifier: principal }
  {
    name: (string-ascii 50),
    authorized: bool,
    verification-count: uint
  }
)

(define-map verifier-arrays
  { verifier: principal, array-id: uint }
  { assigned: bool }
)

;; Public Functions

;; Register a new solar array
(define-public (register-array (location (string-ascii 100)) (capacity-kwh uint) (installation-date uint))
  (let
    (
      (new-array-id (+ (var-get total-arrays) u1))
    )
    (asserts! (> capacity-kwh u0) err-invalid-data)
    (asserts! (> installation-date u0) err-invalid-data)
    (asserts! (is-none (map-get? solar-arrays { array-id: new-array-id })) err-already-exists)
    
    (map-set solar-arrays
      { array-id: new-array-id }
      {
        location: location,
        capacity-kwh: capacity-kwh,
        installation-date: installation-date,
        operator: tx-sender,
        total-generated: u0,
        last-updated: burn-block-height,
        active: true
      }
    )
    
    (map-set array-record-count
      { array-id: new-array-id }
      { count: u0 }
    )
    
    (var-set total-arrays new-array-id)
    (ok new-array-id)
  )
)

;; Authorize a verifier
(define-public (authorize-verifier (verifier principal) (name (string-ascii 50)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set authorized-verifiers
      { verifier: verifier }
      {
        name: name,
        authorized: true,
        verification-count: u0
      }
    )
    (ok true)
  )
)

;; Assign verifier to an array
(define-public (assign-verifier-to-array (verifier principal) (array-id uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-some (get-array-info array-id)) err-array-not-found)
    (asserts! (is-authorized-verifier verifier) err-not-authorized)
    
    (map-set verifier-arrays
      { verifier: verifier, array-id: array-id }
      { assigned: true }
    )
    (ok true)
  )
)

;; Submit generation data
(define-public (submit-generation-data (array-id uint) (kwh-generated uint) (tariff-rate uint))
  (let
    (
      (array-info (unwrap! (get-array-info array-id) err-array-not-found))
      (record-count-info (unwrap! (map-get? array-record-count { array-id: array-id }) err-array-not-found))
      (new-record-id (+ (get count record-count-info) u1))
      (verifier-assignment (map-get? verifier-arrays { verifier: tx-sender, array-id: array-id }))
    )
    (asserts! (is-authorized-verifier tx-sender) err-not-authorized)
    (asserts! (is-some verifier-assignment) err-not-authorized)
    (asserts! (get assigned (unwrap! verifier-assignment err-not-authorized)) err-not-authorized)
    (asserts! (> kwh-generated u0) err-invalid-data)
    (asserts! (> tariff-rate u0) err-invalid-data)
    (asserts! (get active array-info) err-invalid-data)
    
    (map-set generation-records
      { array-id: array-id, record-id: new-record-id }
      {
        kwh-generated: kwh-generated,
        verification-date: burn-block-height,
        verifier: tx-sender,
        tariff-rate: tariff-rate,
        verified: true
      }
    )
    
    (map-set array-record-count
      { array-id: array-id }
      { count: new-record-id }
    )
    
    (map-set solar-arrays
      { array-id: array-id }
      (merge array-info {
        total-generated: (+ (get total-generated array-info) kwh-generated),
        last-updated: burn-block-height
      })
    )
    
    (var-set total-generation (+ (var-get total-generation) kwh-generated))
    
    (ok new-record-id)
  )
)

;; Update array status
(define-public (update-array-status (array-id uint) (active bool))
  (let
    (
      (array-info (unwrap! (get-array-info array-id) err-array-not-found))
    )
    (asserts! (or (is-eq tx-sender contract-owner) (is-eq tx-sender (get operator array-info))) err-owner-only)
    
    (map-set solar-arrays
      { array-id: array-id }
      (merge array-info { active: active })
    )
    (ok true)
  )
)

;; Read-only Functions

(define-read-only (get-array-info (array-id uint))
  (map-get? solar-arrays { array-id: array-id })
)

(define-read-only (get-generation-record (array-id uint) (record-id uint))
  (map-get? generation-records { array-id: array-id, record-id: record-id })
)

(define-read-only (get-array-record-count (array-id uint))
  (map-get? array-record-count { array-id: array-id })
)

(define-read-only (get-total-arrays)
  (ok (var-get total-arrays))
)

(define-read-only (get-total-generation)
  (ok (var-get total-generation))
)

(define-read-only (is-authorized-verifier (verifier principal))
  (match (map-get? authorized-verifiers { verifier: verifier })
    verifier-info (get authorized verifier-info)
    false
  )
)

(define-read-only (get-verifier-info (verifier principal))
  (map-get? authorized-verifiers { verifier: verifier })
)

(define-read-only (is-verifier-assigned (verifier principal) (array-id uint))
  (match (map-get? verifier-arrays { verifier: verifier, array-id: array-id })
    assignment (get assigned assignment)
    false
  )
)

(define-read-only (get-contract-owner)
  (ok contract-owner)
)

;; title: generation-oracle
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

