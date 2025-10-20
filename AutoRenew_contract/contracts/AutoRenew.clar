;; title: AutoRenew
;; version: 1.0.0
;; summary: Automated renewal invoicing protocol with customizable reminder schedules and payment retry logic
;; description: This contract manages subscription-based renewals with configurable reminder schedules,
;;              payment retry mechanisms, and automated invoice generation.

;; constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_SUBSCRIPTION_NOT_FOUND (err u101))
(define-constant ERR_SUBSCRIPTION_ALREADY_EXISTS (err u102))
(define-constant ERR_INVALID_AMOUNT (err u103))
(define-constant ERR_INVALID_INTERVAL (err u104))
(define-constant ERR_PAYMENT_FAILED (err u105))
(define-constant ERR_SUBSCRIPTION_CANCELLED (err u106))
(define-constant ERR_REMINDER_NOT_FOUND (err u107))
(define-constant ERR_MAX_RETRIES_EXCEEDED (err u108))

;; data vars
(define-data-var next-subscription-id uint u1)
(define-data-var next-invoice-id uint u1)
(define-data-var platform-fee-percentage uint u5) ;; 5% default platform fee

;; data maps
;; Subscription management
(define-map subscriptions
    { subscription-id: uint }
    {
        merchant: principal,
        customer: principal,
        amount: uint,
        interval-blocks: uint,
        next-renewal-block: uint,
        active: bool,
        max-retries: uint,
        current-retries: uint,
        auto-cancel-on-failure: bool
    }
)

;; Reminder schedules (blocks before renewal)
(define-map reminder-schedules
    { subscription-id: uint, reminder-index: uint }
    { blocks-before-renewal: uint }
)

(define-map reminder-count
    { subscription-id: uint }
    { count: uint }
)

;; Invoice records
(define-map invoices
    { invoice-id: uint }
    {
        subscription-id: uint,
        customer: principal,
        merchant: principal,
        amount: uint,
        due-block: uint,
        paid: bool,
        payment-block: (optional uint),
        retry-count: uint
    }
)

;; Customer subscription lookup
(define-map customer-subscriptions
    { customer: principal, index: uint }
    { subscription-id: uint }
)

(define-map customer-subscription-count
    { customer: principal }
    { count: uint }
)

;; Merchant subscription lookup
(define-map merchant-subscriptions
    { merchant: principal, index: uint }
    { subscription-id: uint }
)

(define-map merchant-subscription-count
    { merchant: principal }
    { count: uint }
)

;; public functions

;; Create a new subscription
(define-public (create-subscription
    (customer principal)
    (amount uint)
    (interval-blocks uint)
    (max-retries uint)
    (auto-cancel bool))
    (let
        (
            (subscription-id (var-get next-subscription-id))
            (merchant tx-sender)
            (customer-count (default-to u0 (get count (map-get? customer-subscription-count { customer: customer }))))
            (merchant-count (default-to u0 (get count (map-get? merchant-subscription-count { merchant: merchant }))))
        )
        ;; Validate inputs
        (asserts! (> amount u0) ERR_INVALID_AMOUNT)
        (asserts! (> interval-blocks u0) ERR_INVALID_INTERVAL)

        ;; Create subscription
        (map-set subscriptions
            { subscription-id: subscription-id }
            {
                merchant: merchant,
                customer: customer,
                amount: amount,
                interval-blocks: interval-blocks,
                next-renewal-block: (+ stacks-block-height interval-blocks),
                active: true,
                max-retries: max-retries,
                current-retries: u0,
                auto-cancel-on-failure: auto-cancel
            }
        )

        ;; Update customer lookup
        (map-set customer-subscriptions
            { customer: customer, index: customer-count }
            { subscription-id: subscription-id }
        )
        (map-set customer-subscription-count
            { customer: customer }
            { count: (+ customer-count u1) }
        )

        ;; Update merchant lookup
        (map-set merchant-subscriptions
            { merchant: merchant, index: merchant-count }
            { subscription-id: subscription-id }
        )
        (map-set merchant-subscription-count
            { merchant: merchant }
            { count: (+ merchant-count u1) }
        )

        ;; Increment subscription ID
        (var-set next-subscription-id (+ subscription-id u1))

        (ok subscription-id)
    )
)

;; Add reminder schedule to a subscription
(define-public (add-reminder-schedule
    (subscription-id uint)
    (blocks-before-renewal uint))
    (let
        (
            (subscription (unwrap! (map-get? subscriptions { subscription-id: subscription-id }) ERR_SUBSCRIPTION_NOT_FOUND))
            (reminder-idx (default-to u0 (get count (map-get? reminder-count { subscription-id: subscription-id }))))
        )
        ;; Only merchant can add reminders
        (asserts! (is-eq tx-sender (get merchant subscription)) ERR_UNAUTHORIZED)
        (asserts! (get active subscription) ERR_SUBSCRIPTION_CANCELLED)

        ;; Add reminder
        (map-set reminder-schedules
            { subscription-id: subscription-id, reminder-index: reminder-idx }
            { blocks-before-renewal: blocks-before-renewal }
        )

        ;; Update reminder count
        (map-set reminder-count
            { subscription-id: subscription-id }
            { count: (+ reminder-idx u1) }
        )

        (ok reminder-idx)
    )
)

;; Process renewal payment
(define-public (process-renewal (subscription-id uint))
    (let
        (
            (subscription (unwrap! (map-get? subscriptions { subscription-id: subscription-id }) ERR_SUBSCRIPTION_NOT_FOUND))
            (invoice-id (var-get next-invoice-id))
            (amount (get amount subscription))
            (platform-fee (/ (* amount (var-get platform-fee-percentage)) u100))
            (merchant-amount (- amount platform-fee))
        )
        ;; Validate subscription is active and due
        (asserts! (get active subscription) ERR_SUBSCRIPTION_CANCELLED)
        (asserts! (>= stacks-block-height (get next-renewal-block subscription)) ERR_UNAUTHORIZED)

        ;; Attempt payment from customer to merchant
        (match (stx-transfer? merchant-amount (get customer subscription) (get merchant subscription))
            success
                (begin
                    ;; Transfer platform fee to contract owner
                    (try! (stx-transfer? platform-fee (get customer subscription) CONTRACT_OWNER))

                    ;; Create paid invoice
                    (map-set invoices
                        { invoice-id: invoice-id }
                        {
                            subscription-id: subscription-id,
                            customer: (get customer subscription),
                            merchant: (get merchant subscription),
                            amount: amount,
                            due-block: (get next-renewal-block subscription),
                            paid: true,
                            payment-block: (some stacks-block-height),
                            retry-count: (get current-retries subscription)
                        }
                    )

                    ;; Update subscription for next renewal
                    (map-set subscriptions
                        { subscription-id: subscription-id }
                        (merge subscription {
                            next-renewal-block: (+ stacks-block-height (get interval-blocks subscription)),
                            current-retries: u0
                        })
                    )

                    ;; Increment invoice ID
                    (var-set next-invoice-id (+ invoice-id u1))

                    (ok invoice-id)
                )
            error
                (begin
                    ;; Payment failed, create unpaid invoice and handle retry logic
                    (map-set invoices
                        { invoice-id: invoice-id }
                        {
                            subscription-id: subscription-id,
                            customer: (get customer subscription),
                            merchant: (get merchant subscription),
                            amount: amount,
                            due-block: (get next-renewal-block subscription),
                            paid: false,
                            payment-block: none,
                            retry-count: (get current-retries subscription)
                        }
                    )

                    ;; Increment retry counter
                    (let ((new-retry-count (+ (get current-retries subscription) u1)))
                        ;; Check if max retries exceeded
                        (if (>= new-retry-count (get max-retries subscription))
                            (begin
                                ;; Auto-cancel if configured
                                (if (get auto-cancel-on-failure subscription)
                                    (map-set subscriptions
                                        { subscription-id: subscription-id }
                                        (merge subscription { active: false, current-retries: new-retry-count })
                                    )
                                    (map-set subscriptions
                                        { subscription-id: subscription-id }
                                        (merge subscription { current-retries: new-retry-count })
                                    )
                                )
                                (var-set next-invoice-id (+ invoice-id u1))
                                ERR_MAX_RETRIES_EXCEEDED
                            )
                            (begin
                                ;; Update retry count and schedule next retry
                                (map-set subscriptions
                                    { subscription-id: subscription-id }
                                    (merge subscription { current-retries: new-retry-count })
                                )
                                (var-set next-invoice-id (+ invoice-id u1))
                                ERR_PAYMENT_FAILED
                            )
                        )
                    )
                )
        )
    )
)

;; Retry payment for a failed invoice
(define-public (retry-payment (invoice-id uint))
    (let
        (
            (invoice (unwrap! (map-get? invoices { invoice-id: invoice-id }) ERR_SUBSCRIPTION_NOT_FOUND))
            (subscription-id (get subscription-id invoice))
            (subscription (unwrap! (map-get? subscriptions { subscription-id: subscription-id }) ERR_SUBSCRIPTION_NOT_FOUND))
            (amount (get amount invoice))
            (platform-fee (/ (* amount (var-get platform-fee-percentage)) u100))
            (merchant-amount (- amount platform-fee))
        )
        ;; Validate invoice is unpaid
        (asserts! (not (get paid invoice)) ERR_UNAUTHORIZED)
        (asserts! (get active subscription) ERR_SUBSCRIPTION_CANCELLED)
        (asserts! (< (get current-retries subscription) (get max-retries subscription)) ERR_MAX_RETRIES_EXCEEDED)

        ;; Attempt payment
        (match (stx-transfer? merchant-amount (get customer invoice) (get merchant invoice))
            success
                (begin
                    ;; Transfer platform fee
                    (try! (stx-transfer? platform-fee (get customer invoice) CONTRACT_OWNER))

                    ;; Update invoice as paid
                    (map-set invoices
                        { invoice-id: invoice-id }
                        (merge invoice {
                            paid: true,
                            payment-block: (some stacks-block-height),
                            retry-count: (get current-retries subscription)
                        })
                    )

                    ;; Reset retry counter and update next renewal
                    (map-set subscriptions
                        { subscription-id: subscription-id }
                        (merge subscription {
                            next-renewal-block: (+ stacks-block-height (get interval-blocks subscription)),
                            current-retries: u0
                        })
                    )

                    (ok true)
                )
            error
                (begin
                    ;; Increment retry counter
                    (let ((new-retry-count (+ (get current-retries subscription) u1)))
                        (if (>= new-retry-count (get max-retries subscription))
                            (begin
                                (if (get auto-cancel-on-failure subscription)
                                    (map-set subscriptions
                                        { subscription-id: subscription-id }
                                        (merge subscription { active: false, current-retries: new-retry-count })
                                    )
                                    (map-set subscriptions
                                        { subscription-id: subscription-id }
                                        (merge subscription { current-retries: new-retry-count })
                                    )
                                )
                                ERR_MAX_RETRIES_EXCEEDED
                            )
                            (begin
                                (map-set subscriptions
                                    { subscription-id: subscription-id }
                                    (merge subscription { current-retries: new-retry-count })
                                )
                                ERR_PAYMENT_FAILED
                            )
                        )
                    )
                )
        )
    )
)

;; Cancel subscription
(define-public (cancel-subscription (subscription-id uint))
    (let
        (
            (subscription (unwrap! (map-get? subscriptions { subscription-id: subscription-id }) ERR_SUBSCRIPTION_NOT_FOUND))
        )
        ;; Only customer or merchant can cancel
        (asserts!
            (or
                (is-eq tx-sender (get customer subscription))
                (is-eq tx-sender (get merchant subscription))
            )
            ERR_UNAUTHORIZED
        )

        ;; Mark subscription as inactive
        (map-set subscriptions
            { subscription-id: subscription-id }
            (merge subscription { active: false })
        )

        (ok true)
    )
)

;; Reactivate subscription
(define-public (reactivate-subscription (subscription-id uint))
    (let
        (
            (subscription (unwrap! (map-get? subscriptions { subscription-id: subscription-id }) ERR_SUBSCRIPTION_NOT_FOUND))
        )
        ;; Only merchant can reactivate
        (asserts! (is-eq tx-sender (get merchant subscription)) ERR_UNAUTHORIZED)
        (asserts! (not (get active subscription)) ERR_UNAUTHORIZED)

        ;; Reactivate and reset
        (map-set subscriptions
            { subscription-id: subscription-id }
            (merge subscription {
                active: true,
                current-retries: u0,
                next-renewal-block: (+ stacks-block-height (get interval-blocks subscription))
            })
        )

        (ok true)
    )
)

;; Update platform fee (only contract owner)
(define-public (set-platform-fee (new-fee-percentage uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (asserts! (<= new-fee-percentage u100) ERR_INVALID_AMOUNT)
        (var-set platform-fee-percentage new-fee-percentage)
        (ok true)
    )
)

;; read only functions

;; Get subscription details
(define-read-only (get-subscription (subscription-id uint))
    (map-get? subscriptions { subscription-id: subscription-id })
)

;; Get invoice details
(define-read-only (get-invoice (invoice-id uint))
    (map-get? invoices { invoice-id: invoice-id })
)

;; Get reminder schedule
(define-read-only (get-reminder-schedule (subscription-id uint) (reminder-index uint))
    (map-get? reminder-schedules { subscription-id: subscription-id, reminder-index: reminder-index })
)

;; Get customer subscription by index
(define-read-only (get-customer-subscription (customer principal) (index uint))
    (map-get? customer-subscriptions { customer: customer, index: index })
)

;; Get customer subscription count
(define-read-only (get-customer-subscription-count (customer principal))
    (default-to u0 (get count (map-get? customer-subscription-count { customer: customer })))
)

;; Get merchant subscription by index
(define-read-only (get-merchant-subscription (merchant principal) (index uint))
    (map-get? merchant-subscriptions { merchant: merchant, index: index })
)

;; Get merchant subscription count
(define-read-only (get-merchant-subscription-count (merchant principal))
    (default-to u0 (get count (map-get? merchant-subscription-count { merchant: merchant })))
)

;; Get reminder count for subscription
(define-read-only (get-reminder-count (subscription-id uint))
    (default-to u0 (get count (map-get? reminder-count { subscription-id: subscription-id })))
)

;; Get platform fee percentage
(define-read-only (get-platform-fee-percentage)
    (ok (var-get platform-fee-percentage))
)

;; Get next subscription ID
(define-read-only (get-next-subscription-id)
    (ok (var-get next-subscription-id))
)

;; Get next invoice ID
(define-read-only (get-next-invoice-id)
    (ok (var-get next-invoice-id))
)

;; Check if renewal is due
(define-read-only (is-renewal-due (subscription-id uint))
    (match (map-get? subscriptions { subscription-id: subscription-id })
        subscription
            (ok (and
                (get active subscription)
                (>= stacks-block-height (get next-renewal-block subscription))
            ))
        (ok false)
    )
)

;; Check if reminder should be sent
(define-read-only (should-send-reminder (subscription-id uint) (reminder-index uint))
    (match (map-get? subscriptions { subscription-id: subscription-id })
        subscription
            (match (map-get? reminder-schedules { subscription-id: subscription-id, reminder-index: reminder-index })
                reminder
                    (let
                        (
                            (blocks-until-renewal (- (get next-renewal-block subscription) stacks-block-height))
                        )
                        (ok (and
                            (get active subscription)
                            (<= blocks-until-renewal (get blocks-before-renewal reminder))
                            (> blocks-until-renewal u0)
                        ))
                    )
                (ok false)
            )
        (ok false)
    )
)
