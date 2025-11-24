;; Loyalty Rewards - Decentralized Customer Loyalty Platform
;; Blockchain-based loyalty programs with earning, redemption, and exchange

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u500))
(define-constant err-not-authorized (err u501))
(define-constant err-program-not-found (err u502))
(define-constant err-invalid-amount (err u503))
(define-constant err-insufficient-points (err u504))
(define-constant err-reward-not-found (err u505))
(define-constant err-reward-unavailable (err u506))
(define-constant err-not-verified-business (err u507))
(define-constant err-program-paused (err u508))
(define-constant err-system-paused (err u509))
(define-constant err-invalid-tier (err u510))
(define-constant err-already-redeemed (err u511))
(define-constant err-invalid-exchange-rate (err u512))
(define-constant err-same-program (err u513))
(define-constant err-transfer-failed (err u514))
(define-constant err-already-verified (err u515))

;; Tier constants
(define-constant tier-bronze u1)
(define-constant tier-silver u2)
(define-constant tier-gold u3)
(define-constant tier-platinum u4)

;; Tier thresholds
(define-constant silver-threshold u1000)
(define-constant gold-threshold u5000)
(define-constant platinum-threshold u10000)

;; Multipliers (in basis points, 10000 = 1x)
(define-constant bronze-multiplier u10000)
(define-constant silver-multiplier u12500)
(define-constant gold-multiplier u15000)
(define-constant platinum-multiplier u20000)

;; Data Variables
(define-data-var system-paused bool false)
(define-data-var total-programs uint u0)
(define-data-var total-points-issued uint u0)
(define-data-var total-rewards-redeemed uint u0)
(define-data-var platform-fee-rate uint u50) ;; 0.5% in basis points

;; Data Maps

;; Loyalty programs
(define-map programs
  uint
  {
    owner: principal,
    name: (string-ascii 100),
    description: (string-ascii 500),
    points-per-stx: uint,
    total-points-issued: uint,
    total-customers: uint,
    active: bool,
    created-at: uint
  }
)

;; Customer balances and tiers
(define-map customer-accounts
  { customer: principal, program-id: uint }
  {
    points-balance: uint,
    total-earned: uint,
    total-redeemed: uint,
    tier: uint,
    last-activity: uint,
    referrals: uint
  }
)

;; Rewards catalog
(define-map rewards
  { program-id: uint, reward-id: uint }
  {
    name: (string-ascii 100),
    points-cost: uint,
    quantity-available: uint,
    quantity-redeemed: uint,
    active: bool,
    created-at: uint
  }
)

;; Reward counter per program
(define-map program-reward-count uint uint)

;; Verified businesses
(define-map verified-businesses principal bool)

;; Exchange rates between programs
(define-map exchange-rates
  { from-program: uint, to-program: uint }
  uint
)

;; Redemption history
(define-map redemption-history
  { customer: principal, program-id: uint, reward-id: uint, redemption-number: uint }
  {
    redeemed-at: uint,
    points-spent: uint
  }
)

(define-map customer-redemption-count { customer: principal, program-id: uint } uint)

;; Private Functions

(define-private (is-contract-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (is-program-owner (program-id uint))
  (match (map-get? programs program-id)
    program (is-eq tx-sender (get owner program))
    false
  )
)

(define-private (get-customer-account (customer principal) (program-id uint))
  (default-to
    {
      points-balance: u0,
      total-earned: u0,
      total-redeemed: u0,
      tier: tier-bronze,
      last-activity: u0,
      referrals: u0
    }
    (map-get? customer-accounts { customer: customer, program-id: program-id })
  )
)

(define-private (calculate-tier-from-points (total-points uint))
  (if (>= total-points platinum-threshold)
    tier-platinum
    (if (>= total-points gold-threshold)
      tier-gold
      (if (>= total-points silver-threshold)
        tier-silver
        tier-bronze
      )
    )
  )
)

(define-private (get-tier-multiplier (tier uint))
  (if (is-eq tier tier-platinum)
    platinum-multiplier
    (if (is-eq tier tier-gold)
      gold-multiplier
      (if (is-eq tier tier-silver)
        silver-multiplier
        bronze-multiplier
      )
    )
  )
)

(define-private (apply-multiplier (base-points uint) (multiplier uint))
  (/ (* base-points multiplier) u10000)
)

;; Public Functions

;; Create a new loyalty program (verified businesses only)
(define-public (create-program (name (string-ascii 100)) (description (string-ascii 500)) (points-per-stx uint))
  (let
    (
      (program-id (var-get total-programs))
      (creator tx-sender)
    )
    (asserts! (not (var-get system-paused)) err-system-paused)
    (asserts! (default-to false (map-get? verified-businesses creator)) err-not-verified-business)
    (asserts! (> (len name) u0) err-invalid-amount)
    (asserts! (> points-per-stx u0) err-invalid-amount)
    
    (map-set programs program-id
      {
        owner: creator,
        name: name,
        description: description,
        points-per-stx: points-per-stx,
        total-points-issued: u0,
        total-customers: u0,
        active: true,
        created-at: stacks-block-height
      }
    )
    
    (var-set total-programs (+ program-id u1))
    (ok program-id)
  )
)

;; Issue points to customer (program owner only)
(define-public (issue-points (program-id uint) (customer principal) (points uint) (reference (string-ascii 100)))
  (let
    (
      (program (unwrap! (map-get? programs program-id) err-program-not-found))
      (account (get-customer-account customer program-id))
      (current-tier (get tier account))
      (multiplier (get-tier-multiplier current-tier))
      (bonus-points (apply-multiplier points multiplier))
      (new-balance (+ (get points-balance account) bonus-points))
      (new-total-earned (+ (get total-earned account) bonus-points))
      (new-tier (calculate-tier-from-points new-total-earned))
    )
    (asserts! (not (var-get system-paused)) err-system-paused)
    (asserts! (is-program-owner program-id) err-not-authorized)
    (asserts! (get active program) err-program-paused)
    (asserts! (> points u0) err-invalid-amount)
    
    (map-set customer-accounts
      { customer: customer, program-id: program-id }
      {
        points-balance: new-balance,
        total-earned: new-total-earned,
        total-redeemed: (get total-redeemed account),
        tier: new-tier,
        last-activity: stacks-block-height,
        referrals: (get referrals account)
      }
    )
    
    (map-set programs program-id
      (merge program {
        total-points-issued: (+ (get total-points-issued program) bonus-points),
        total-customers: (if (is-eq (get points-balance account) u0)
          (+ (get total-customers program) u1)
          (get total-customers program)
        )
      })
    )
    
    (var-set total-points-issued (+ (var-get total-points-issued) bonus-points))
    (ok bonus-points)
  )
)

;; Create a reward in the catalog (program owner only)
(define-public (create-reward (program-id uint) (name (string-ascii 100)) (points-cost uint) (quantity uint))
  (let
    (
      (program (unwrap! (map-get? programs program-id) err-program-not-found))
      (reward-count (default-to u0 (map-get? program-reward-count program-id)))
    )
    (asserts! (not (var-get system-paused)) err-system-paused)
    (asserts! (is-program-owner program-id) err-not-authorized)
    (asserts! (> (len name) u0) err-invalid-amount)
    (asserts! (> points-cost u0) err-invalid-amount)
    (asserts! (> quantity u0) err-invalid-amount)
    
    (map-set rewards
      { program-id: program-id, reward-id: reward-count }
      {
        name: name,
        points-cost: points-cost,
        quantity-available: quantity,
        quantity-redeemed: u0,
        active: true,
        created-at: stacks-block-height
      }
    )
    
    (map-set program-reward-count program-id (+ reward-count u1))
    (ok reward-count)
  )
)

;; Redeem points for a reward
(define-public (redeem-reward (program-id uint) (reward-id uint))
  (let
    (
      (program (unwrap! (map-get? programs program-id) err-program-not-found))
      (reward (unwrap! (map-get? rewards { program-id: program-id, reward-id: reward-id }) err-reward-not-found))
      (customer tx-sender)
      (account (get-customer-account customer program-id))
      (points-cost (get points-cost reward))
      (redemption-count (default-to u0 (map-get? customer-redemption-count { customer: customer, program-id: program-id })))
    )
    (asserts! (not (var-get system-paused)) err-system-paused)
    (asserts! (get active program) err-program-paused)
    (asserts! (get active reward) err-reward-unavailable)
    (asserts! (>= (get points-balance account) points-cost) err-insufficient-points)
    (asserts! (> (get quantity-available reward) (get quantity-redeemed reward)) err-reward-unavailable)
    
    (map-set customer-accounts
      { customer: customer, program-id: program-id }
      (merge account {
        points-balance: (- (get points-balance account) points-cost),
        total-redeemed: (+ (get total-redeemed account) points-cost),
        last-activity: stacks-block-height
      })
    )
    
    (map-set rewards
      { program-id: program-id, reward-id: reward-id }
      (merge reward {
        quantity-redeemed: (+ (get quantity-redeemed reward) u1)
      })
    )
    
    (map-set redemption-history
      { customer: customer, program-id: program-id, reward-id: reward-id, redemption-number: redemption-count }
      {
        redeemed-at: stacks-block-height,
        points-spent: points-cost
      }
    )
    
    (map-set customer-redemption-count { customer: customer, program-id: program-id } (+ redemption-count u1))
    (var-set total-rewards-redeemed (+ (var-get total-rewards-redeemed) u1))
    
    (ok true)
  )
)

;; Transfer points to another user
(define-public (transfer-points (program-id uint) (recipient principal) (amount uint))
  (let
    (
      (program (unwrap! (map-get? programs program-id) err-program-not-found))
      (sender tx-sender)
      (sender-account (get-customer-account sender program-id))
      (recipient-account (get-customer-account recipient program-id))
    )
    (asserts! (not (var-get system-paused)) err-system-paused)
    (asserts! (get active program) err-program-paused)
    (asserts! (>= (get points-balance sender-account) amount) err-insufficient-points)
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (not (is-eq sender recipient)) err-not-authorized)
    
    (map-set customer-accounts
      { customer: sender, program-id: program-id }
      (merge sender-account {
        points-balance: (- (get points-balance sender-account) amount),
        last-activity: stacks-block-height
      })
    )
    
    (map-set customer-accounts
      { customer: recipient, program-id: program-id }
      (merge recipient-account {
        points-balance: (+ (get points-balance recipient-account) amount),
        last-activity: stacks-block-height
      })
    )
    
    (ok true)
  )
)

;; Exchange points between programs
(define-public (exchange-points (from-program uint) (to-program uint) (amount uint))
  (let
    (
      (exchanger tx-sender)
      (from-prog (unwrap! (map-get? programs from-program) err-program-not-found))
      (to-prog (unwrap! (map-get? programs to-program) err-program-not-found))
      (from-account (get-customer-account exchanger from-program))
      (to-account (get-customer-account exchanger to-program))
      (exchange-rate (default-to u10000 (map-get? exchange-rates { from-program: from-program, to-program: to-program })))
      (converted-amount (/ (* amount exchange-rate) u10000))
    )
    (asserts! (not (var-get system-paused)) err-system-paused)
    (asserts! (not (is-eq from-program to-program)) err-same-program)
    (asserts! (get active from-prog) err-program-paused)
    (asserts! (get active to-prog) err-program-paused)
    (asserts! (>= (get points-balance from-account) amount) err-insufficient-points)
    (asserts! (> exchange-rate u0) err-invalid-exchange-rate)
    
    (map-set customer-accounts
      { customer: exchanger, program-id: from-program }
      (merge from-account {
        points-balance: (- (get points-balance from-account) amount)
      })
    )
    
    (map-set customer-accounts
      { customer: exchanger, program-id: to-program }
      (merge to-account {
        points-balance: (+ (get points-balance to-account) converted-amount)
      })
    )
    
    (ok converted-amount)
  )
)

;; Update reward details (program owner only)
(define-public (update-reward (program-id uint) (reward-id uint) (new-quantity uint) (new-active bool))
  (let
    (
      (reward (unwrap! (map-get? rewards { program-id: program-id, reward-id: reward-id }) err-reward-not-found))
    )
    (asserts! (is-program-owner program-id) err-not-authorized)
    
    (map-set rewards
      { program-id: program-id, reward-id: reward-id }
      (merge reward {
        quantity-available: new-quantity,
        active: new-active
      })
    )
    
    (ok true)
  )
)

;; Pause program (program owner only)
(define-public (pause-program (program-id uint))
  (let
    (
      (program (unwrap! (map-get? programs program-id) err-program-not-found))
    )
    (asserts! (is-program-owner program-id) err-not-authorized)
    
    (map-set programs program-id
      (merge program { active: false })
    )
    
    (ok true)
  )
)

;; Resume program (program owner only)
(define-public (resume-program (program-id uint))
  (let
    (
      (program (unwrap! (map-get? programs program-id) err-program-not-found))
    )
    (asserts! (is-program-owner program-id) err-not-authorized)
    
    (map-set programs program-id
      (merge program { active: true })
    )
    
    (ok true)
  )
)

;; Administrative Functions

(define-public (verify-business (business principal))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (asserts! (is-none (map-get? verified-businesses business)) err-already-verified)
    (map-set verified-businesses business true)
    (ok true)
  )
)

(define-public (set-exchange-rate (from-program uint) (to-program uint) (rate uint))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (asserts! (> rate u0) err-invalid-exchange-rate)
    (map-set exchange-rates { from-program: from-program, to-program: to-program } rate)
    (ok true)
  )
)

(define-public (emergency-pause)
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (var-set system-paused true)
    (ok true)
  )
)

(define-public (emergency-resume)
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (var-set system-paused false)
    (ok true)
  )
)

;; Read-Only Functions

(define-read-only (get-program-details (program-id uint))
  (map-get? programs program-id)
)

(define-read-only (get-customer-balance (customer principal) (program-id uint))
  (get points-balance (get-customer-account customer program-id))
)

(define-read-only (get-customer-tier (customer principal) (program-id uint))
  (get tier (get-customer-account customer program-id))
)

(define-read-only (get-customer-full-account (customer principal) (program-id uint))
  (get-customer-account customer program-id)
)

(define-read-only (get-reward-details (program-id uint) (reward-id uint))
  (map-get? rewards { program-id: program-id, reward-id: reward-id })
)

(define-read-only (calculate-tier (total-points uint))
  (ok (calculate-tier-from-points total-points))
)

(define-read-only (get-earning-multiplier (tier uint))
  (ok (get-tier-multiplier tier))
)

(define-read-only (get-points-value (program-id uint) (points uint))
  (match (map-get? programs program-id)
    program (ok (/ points (get points-per-stx program)))
    err-program-not-found
  )
)

(define-read-only (is-verified-business (business principal))
  (default-to false (map-get? verified-businesses business))
)

(define-read-only (get-program-stats)
  {
    total-programs: (var-get total-programs),
    total-points-issued: (var-get total-points-issued),
    total-rewards-redeemed: (var-get total-rewards-redeemed),
    system-paused: (var-get system-paused)
  }
)

(define-read-only (estimate-redemption-cost (program-id uint) (reward-id uint))
  (match (map-get? rewards { program-id: program-id, reward-id: reward-id })
    reward (ok (get points-cost reward))
    err-reward-not-found
  )
)

(define-read-only (get-exchange-rate (from-program uint) (to-program uint))
  (ok (default-to u10000 (map-get? exchange-rates { from-program: from-program, to-program: to-program })))
)

(define-read-only (get-reward-count (program-id uint))
  (ok (default-to u0 (map-get? program-reward-count program-id)))
)

(define-read-only (calculate-bonus-points (base-points uint) (tier uint))
  (ok (apply-multiplier base-points (get-tier-multiplier tier)))
)