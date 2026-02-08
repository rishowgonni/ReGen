;; ReGen Waste-to-Energy Token System
;; A comprehensive smart contract for converting waste processing into tradeable energy credits

;; ===================================
;; CONSTANTS AND ERROR CODES
;; ===================================

;; Error codes
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-ALREADY-EXISTS (err u101))
(define-constant ERR-NOT-FOUND (err u102))
(define-constant ERR-INSUFFICIENT-BALANCE (err u103))
(define-constant ERR-INVALID-AMOUNT (err u104))
(define-constant ERR-INVALID-FACILITY (err u105))
(define-constant ERR-INVALID-WASTE-TYPE (err u106))
(define-constant ERR-CONTRACT-NOT-INITIALIZED (err u107))
(define-constant ERR-ALREADY-INITIALIZED (err u108))
(define-constant ERR-ZERO-QUANTITY (err u109))
(define-constant ERR-FACILITY-NOT-AUTHORIZED (err u110))

;; Contract constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant TOKEN-NAME "Renewable Energy Token")
(define-constant TOKEN-SYMBOL "RET")
(define-constant TOKEN-DECIMALS u6)
(define-constant MAX-FACILITY-NAME-LENGTH u100)
(define-constant MAX-WASTE-TYPE-NAME-LENGTH u50)

;; ===================================
;; DATA VARIABLES
;; ===================================

;; Contract state
(define-data-var contract-initialized bool false)
(define-data-var total-supply uint u0)
(define-data-var next-facility-id uint u1)
(define-data-var next-waste-type-id uint u1)
(define-data-var next-processing-id uint u1)

;; ===================================
;; DATA MAPS
;; ===================================

;; Energy credit balances for each account
(define-map balances principal uint)

;; Registered waste processing facilities
(define-map facilities
  uint
  {
    owner: principal,
    name: (string-ascii 100),
    location: (string-ascii 100),
    authorized: bool,
    total-processed: uint,
    registration-block: uint
  }
)

;; Mapping from principal to facility ID
(define-map facility-owners principal uint)

;; Waste types with energy coefficients
(define-map waste-types
  uint
  {
    name: (string-ascii 50),
    energy-coefficient: uint, ;; Credits per kg
    active: bool,
    total-processed: uint
  }
)

;; Mapping from waste type name to ID
(define-map waste-type-names (string-ascii 50) uint)

;; Processing records
(define-map processing-records
  uint
  {
    facility-id: uint,
    waste-type-id: uint,
    quantity: uint, ;; in kg
    energy-credits: uint,
    processor: principal,
    block-height: uint,
    timestamp: uint
  }
)

;; Facility processing history
(define-map facility-processing-history
  {facility-id: uint, record-id: uint}
  bool
)

;; ===================================
;; PRIVATE FUNCTIONS
;; ===================================

;; Check if contract is initialized
(define-private (is-contract-initialized)
  (var-get contract-initialized)
)

;; Check if caller is contract owner
(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

;; Get facility by owner
(define-private (get-facility-id-by-owner (owner principal))
  (map-get? facility-owners owner)
)

;; Check if facility is authorized
(define-private (is-facility-authorized (facility-id uint))
  (match (map-get? facilities facility-id)
    facility (get authorized facility)
    false
  )
)

;; Calculate energy credits from waste processing
(define-private (calculate-energy-credits (waste-type-id uint) (quantity uint))
  (match (map-get? waste-types waste-type-id)
    waste-type
    (let ((coefficient (get energy-coefficient waste-type)))
      (* quantity coefficient)
    )
    u0
  )
)

;; Add credits to account balance
(define-private (add-to-balance (account principal) (amount uint))
  (let ((current-balance (default-to u0 (map-get? balances account))))
    (map-set balances account (+ current-balance amount))
  )
)

;; Subtract credits from account balance
(define-private (subtract-from-balance (account principal) (amount uint))
  (let ((current-balance (default-to u0 (map-get? balances account))))
    (if (>= current-balance amount)
      (begin
        (map-set balances account (- current-balance amount))
        (ok true)
      )
      ERR-INSUFFICIENT-BALANCE
    )
  )
)

;; Update facility processing stats
(define-private (update-facility-stats (facility-id uint) (quantity uint))
  (match (map-get? facilities facility-id)
    facility
    (let ((new-total (+ (get total-processed facility) quantity)))
      (map-set facilities facility-id
        (merge facility {total-processed: new-total})
      )
      (ok true)
    )
    ERR-NOT-FOUND
  )
)

;; Update waste type processing stats
(define-private (update-waste-type-stats (waste-type-id uint) (quantity uint))
  (match (map-get? waste-types waste-type-id)
    waste-type
    (let ((new-total (+ (get total-processed waste-type) quantity)))
      (map-set waste-types waste-type-id
        (merge waste-type {total-processed: new-total})
      )
      (ok true)
    )
    ERR-NOT-FOUND
  )
)

;; ===================================
;; PUBLIC FUNCTIONS - ADMINISTRATIVE
;; ===================================

;; Initialize the contract with default waste types
(define-public (initialize-contract)
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (not (is-contract-initialized)) ERR-ALREADY-INITIALIZED)
    
    ;; Set contract as initialized
    (var-set contract-initialized true)
    
    ;; Initialize default waste types
    (unwrap! (add-waste-type "organic" u100) (err u999))
    (unwrap! (add-waste-type "plastic" u150) (err u999))
    (unwrap! (add-waste-type "metal" u200) (err u999))
    (unwrap! (add-waste-type "paper" u80) (err u999))
    (unwrap! (add-waste-type "electronic" u300) (err u999))
    
    (ok true)
  )
)

;; Register a new waste processing facility
(define-public (register-facility (name (string-ascii 100)) (location (string-ascii 100)))
  (begin
    (asserts! (is-contract-initialized) ERR-CONTRACT-NOT-INITIALIZED)
    (asserts! (is-none (get-facility-id-by-owner tx-sender)) ERR-ALREADY-EXISTS)
    
    (let ((facility-id (var-get next-facility-id)))
      ;; Create facility record
      (map-set facilities facility-id {
        owner: tx-sender,
        name: name,
        location: location,
        authorized: false,
        total-processed: u0,
        registration-block: stacks-block-height
      })
      
      ;; Map owner to facility ID
      (map-set facility-owners tx-sender facility-id)
      
      ;; Increment next facility ID
      (var-set next-facility-id (+ facility-id u1))
      
      (ok facility-id)
    )
  )
)

;; Authorize or deauthorize a facility (admin only)
(define-public (set-facility-authorization (facility-id uint) (authorized bool))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (is-contract-initialized) ERR-CONTRACT-NOT-INITIALIZED)
    
    (match (map-get? facilities facility-id)
      facility
      (begin
        (map-set facilities facility-id
          (merge facility {authorized: authorized})
        )
        (ok true)
      )
      ERR-NOT-FOUND
    )
  )
)

;; Add a new waste type with energy coefficient
(define-public (add-waste-type (name (string-ascii 50)) (energy-coefficient uint))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (> energy-coefficient u0) ERR-INVALID-AMOUNT)
    (asserts! (is-none (map-get? waste-type-names name)) ERR-ALREADY-EXISTS)
    
    (let ((waste-type-id (var-get next-waste-type-id)))
      ;; Create waste type record
      (map-set waste-types waste-type-id {
        name: name,
        energy-coefficient: energy-coefficient,
        active: true,
        total-processed: u0
      })
      
      ;; Map name to waste type ID
      (map-set waste-type-names name waste-type-id)
      
      ;; Increment next waste type ID
      (var-set next-waste-type-id (+ waste-type-id u1))
      
      (ok waste-type-id)
    )
  )
)

;; Update waste type energy coefficient
(define-public (update-waste-type-coefficient (waste-type-id uint) (new-coefficient uint))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (is-contract-initialized) ERR-CONTRACT-NOT-INITIALIZED)
    (asserts! (> new-coefficient u0) ERR-INVALID-AMOUNT)
    
    (match (map-get? waste-types waste-type-id)
      waste-type
      (begin
        (map-set waste-types waste-type-id
          (merge waste-type {energy-coefficient: new-coefficient})
        )
        (ok true)
      )
      ERR-NOT-FOUND
    )
  )
)

;; ===================================
;; PUBLIC FUNCTIONS - CORE OPERATIONS
;; ===================================

;; Process waste and generate energy credits
(define-public (process-waste (waste-type-id uint) (quantity uint))
  (begin
    (asserts! (is-contract-initialized) ERR-CONTRACT-NOT-INITIALIZED)
    (asserts! (> quantity u0) ERR-ZERO-QUANTITY)
    
    ;; Get facility ID for sender
    (let ((facility-id-opt (get-facility-id-by-owner tx-sender)))
      (match facility-id-opt
        facility-id
        (begin
          ;; Check if facility is authorized
          (asserts! (is-facility-authorized facility-id) ERR-FACILITY-NOT-AUTHORIZED)
          
          ;; Verify waste type exists and is active
          (match (map-get? waste-types waste-type-id)
            waste-type
            (begin
              (asserts! (get active waste-type) ERR-INVALID-WASTE-TYPE)
              
              ;; Calculate energy credits
              (let (
                (energy-credits (calculate-energy-credits waste-type-id quantity))
                (processing-id (var-get next-processing-id))
              )
                ;; Create processing record
                (map-set processing-records processing-id {
                  facility-id: facility-id,
                  waste-type-id: waste-type-id,
                  quantity: quantity,
                  energy-credits: energy-credits,
                  processor: tx-sender,
                  block-height: stacks-block-height,
                  timestamp: stacks-block-height
                })
                
                ;; Add to facility processing history
                (map-set facility-processing-history
                  {facility-id: facility-id, record-id: processing-id}
                  true
                )
                
                ;; Update facility stats
                (unwrap! (update-facility-stats facility-id quantity) (err u999))
                
                ;; Update waste type stats
                (unwrap! (update-waste-type-stats waste-type-id quantity) (err u999))
                
                ;; Mint energy credits to facility owner
                (add-to-balance tx-sender energy-credits)
                
                ;; Update total supply
                (var-set total-supply (+ (var-get total-supply) energy-credits))
                
                ;; Increment processing ID
                (var-set next-processing-id (+ processing-id u1))
                
                (ok {processing-id: processing-id, energy-credits: energy-credits})
              )
            )
            ERR-INVALID-WASTE-TYPE
          )
        )
        ERR-INVALID-FACILITY
      )
    )
  )
)

;; Transfer energy credits between accounts
(define-public (transfer-credits (to principal) (amount uint))
  (begin
    (asserts! (is-contract-initialized) ERR-CONTRACT-NOT-INITIALIZED)
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (not (is-eq tx-sender to)) ERR-INVALID-AMOUNT)
    
    ;; Subtract from sender
    (unwrap! (subtract-from-balance tx-sender amount) (err u999))
    
    ;; Add to recipient
    (add-to-balance to amount)
    
    (ok true)
  )
)

;; ===================================
;; READ-ONLY FUNCTIONS
;; ===================================

;; Get energy credit balance for an account
(define-read-only (get-balance (account principal))
  (default-to u0 (map-get? balances account))
)

;; Get total supply of energy credits
(define-read-only (get-total-supply)
  (var-get total-supply)
)

;; Get facility information
(define-read-only (get-facility-info (facility-id uint))
  (map-get? facilities facility-id)
)

;; Get facility ID by owner
(define-read-only (get-facility-by-owner (owner principal))
  (get-facility-id-by-owner owner)
)

;; Get waste type information
(define-read-only (get-waste-type-info (waste-type-id uint))
  (map-get? waste-types waste-type-id)
)

;; Get waste type ID by name
(define-read-only (get-waste-type-by-name (name (string-ascii 50)))
  (map-get? waste-type-names name)
)

;; Get processing record
(define-read-only (get-processing-record (processing-id uint))
  (map-get? processing-records processing-id)
)

;; Check if facility has processing record
(define-read-only (has-facility-processing-record (facility-id uint) (record-id uint))
  (default-to false (map-get? facility-processing-history {facility-id: facility-id, record-id: record-id}))
)

;; Get contract state information
(define-read-only (get-contract-info)
  {
    initialized: (var-get contract-initialized),
    total-supply: (var-get total-supply),
    next-facility-id: (var-get next-facility-id),
    next-waste-type-id: (var-get next-waste-type-id),
    next-processing-id: (var-get next-processing-id),
    token-name: TOKEN-NAME,
    token-symbol: TOKEN-SYMBOL,
    decimals: TOKEN-DECIMALS
  }
)

;; Get all waste type IDs (helper function)
(define-read-only (get-active-waste-types-count)
  (- (var-get next-waste-type-id) u1)
)

;; Check if contract is initialized (public read-only)
(define-read-only (is-initialized)
  (var-get contract-initialized)
)

;; title: waste-to-energy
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

