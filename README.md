# AutoRenew

AutoRenew is an automated renewal invoicing protocol built on the Stacks blockchain with customizable reminder schedules and payment retry logic. The smart contract enables merchants to create subscription-based services with automated payment processing, configurable retry mechanisms, and flexible reminder systems.

## Overview

AutoRenew simplifies subscription management by automating the entire renewal lifecycle from invoice generation to payment processing. The protocol handles payment failures gracefully with configurable retry logic and can automatically cancel subscriptions after repeated failures.

## Features

- **Automated Subscription Management**: Create and manage recurring payment subscriptions with customizable intervals
- **Flexible Reminder System**: Configure multiple reminder schedules for upcoming renewals based on block heights
- **Payment Retry Logic**: Automatic retry mechanism with configurable maximum attempts
- **Auto-Cancellation**: Optional automatic subscription cancellation after maximum retry attempts
- **Invoice Generation**: Automatic invoice creation for each renewal cycle with detailed payment tracking
- **Dual-Party Control**: Both merchants and customers can cancel subscriptions
- **Platform Fee System**: Configurable platform fee percentage (default 5%) distributed to contract owner
- **Comprehensive Lookups**: Efficient indexing for customer and merchant subscription queries
- **Payment Tracking**: Full audit trail of successful and failed payments with retry counts

## Technical Specifications

- **Blockchain**: Stacks
- **Language**: Clarity
- **Version**: 1.0.0
- **Token**: STX (Stacks native token)

### Contract Architecture

The contract uses the following data structures:

- **Subscriptions**: Core subscription data including merchant, customer, amount, interval, and status
- **Invoices**: Payment records with timestamps and retry information
- **Reminder Schedules**: Configurable reminder triggers based on blocks before renewal
- **Lookup Maps**: Efficient customer and merchant subscription indexing

### Error Codes

| Code | Constant | Description |
|------|----------|-------------|
| u100 | ERR_UNAUTHORIZED | Caller lacks required permissions |
| u101 | ERR_SUBSCRIPTION_NOT_FOUND | Subscription ID does not exist |
| u102 | ERR_SUBSCRIPTION_ALREADY_EXISTS | Subscription already created |
| u103 | ERR_INVALID_AMOUNT | Invalid payment amount specified |
| u104 | ERR_INVALID_INTERVAL | Invalid interval blocks specified |
| u105 | ERR_PAYMENT_FAILED | Payment transaction failed |
| u106 | ERR_SUBSCRIPTION_CANCELLED | Subscription is not active |
| u107 | ERR_REMINDER_NOT_FOUND | Reminder schedule not found |
| u108 | ERR_MAX_RETRIES_EXCEEDED | Maximum retry attempts reached |

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) - Clarity smart contract development tool
- [Node.js](https://nodejs.org/) v16 or higher (for testing)
- [Stacks Wallet](https://www.hiro.so/wallet) - For deployment and interaction

### Setup

1. Clone the repository:
```bash
git clone <repository-url>
cd AutoRenew
```

2. Navigate to the contract directory:
```bash
cd AutoRenew_contract
```

3. Install dependencies:
```bash
npm install
```

4. Verify the contract:
```bash
clarinet check
```

5. Run tests:
```bash
clarinet test
```

## Usage Examples

### Creating a Subscription

Merchants can create a subscription for a customer with the following parameters:

```clarity
;; Create a subscription for 100 STX every 144 blocks (~1 day)
;; with 3 max retries and auto-cancel enabled
(contract-call? .AutoRenew create-subscription
    'ST1PQHQKV0RJXZFY1DGX8MNSNYVE3VGZJSRTPGZGM  ;; customer address
    u100000000  ;; 100 STX in microSTX
    u144        ;; interval in blocks (~1 day)
    u3          ;; max retries
    true        ;; auto-cancel on failure
)
```

Returns: `(ok u1)` where u1 is the subscription ID

### Adding Reminder Schedules

Merchants can add multiple reminders for a subscription:

```clarity
;; Send reminder 24 blocks before renewal (~4 hours)
(contract-call? .AutoRenew add-reminder-schedule
    u1   ;; subscription ID
    u24  ;; blocks before renewal
)

;; Send another reminder 6 blocks before renewal (~1 hour)
(contract-call? .AutoRenew add-reminder-schedule
    u1   ;; subscription ID
    u6   ;; blocks before renewal
)
```

### Processing Renewals

Anyone can trigger renewal processing when a subscription is due:

```clarity
;; Process renewal for subscription ID 1
(contract-call? .AutoRenew process-renewal u1)
```

The function will:
- Verify the subscription is active and due for renewal
- Attempt to transfer funds from customer to merchant
- Deduct platform fee and transfer to contract owner
- Create an invoice record
- Update subscription for next renewal cycle
- Handle payment failures with retry logic

### Retrying Failed Payments

For failed payments, retry attempts can be made:

```clarity
;; Retry payment for invoice ID 5
(contract-call? .AutoRenew retry-payment u5)
```

### Cancelling a Subscription

Both customers and merchants can cancel subscriptions:

```clarity
;; Cancel subscription ID 1
(contract-call? .AutoRenew cancel-subscription u1)
```

### Reactivating a Subscription

Merchants can reactivate cancelled subscriptions:

```clarity
;; Reactivate subscription ID 1
(contract-call? .AutoRenew reactivate-subscription u1)
```

### Querying Subscription Data

#### Get Subscription Details
```clarity
(contract-call? .AutoRenew get-subscription u1)
```

Returns subscription information including merchant, customer, amount, next renewal block, and status.

#### Get Invoice Details
```clarity
(contract-call? .AutoRenew get-invoice u1)
```

#### Get Customer Subscriptions
```clarity
;; Get count of subscriptions for a customer
(contract-call? .AutoRenew get-customer-subscription-count 'ST1PQHQKV0RJXZFY1DGX8MNSNYVE3VGZJSRTPGZGM)

;; Get specific subscription by index
(contract-call? .AutoRenew get-customer-subscription 'ST1PQHQKV0RJXZFY1DGX8MNSNYVE3VGZJSRTPGZGM u0)
```

#### Check if Renewal is Due
```clarity
(contract-call? .AutoRenew is-renewal-due u1)
```

#### Check if Reminder Should be Sent
```clarity
(contract-call? .AutoRenew should-send-reminder u1 u0)
```

## Contract Functions Documentation

### Public Functions

#### create-subscription
Creates a new subscription with specified parameters.

**Parameters:**
- `customer` (principal): The customer's Stacks address
- `amount` (uint): Payment amount in microSTX
- `interval-blocks` (uint): Number of blocks between renewals
- `max-retries` (uint): Maximum payment retry attempts
- `auto-cancel` (bool): Whether to auto-cancel after max retries

**Returns:** `(ok subscription-id)` or error

**Authorization:** Any principal (becomes the merchant)

#### add-reminder-schedule
Adds a reminder schedule to a subscription.

**Parameters:**
- `subscription-id` (uint): The subscription ID
- `blocks-before-renewal` (uint): Trigger reminder this many blocks before renewal

**Returns:** `(ok reminder-index)` or error

**Authorization:** Subscription merchant only

#### process-renewal
Processes a renewal payment for a due subscription.

**Parameters:**
- `subscription-id` (uint): The subscription ID to process

**Returns:** `(ok invoice-id)` or error

**Authorization:** Any principal (if subscription is due)

**Behavior:**
- Creates an invoice record
- Attempts STX transfer from customer to merchant
- Transfers platform fee to contract owner
- Updates subscription for next cycle on success
- Increments retry counter on failure
- Auto-cancels if configured and max retries exceeded

#### retry-payment
Retries payment for a failed invoice.

**Parameters:**
- `invoice-id` (uint): The invoice ID to retry

**Returns:** `(ok true)` or error

**Authorization:** Any principal

#### cancel-subscription
Cancels an active subscription.

**Parameters:**
- `subscription-id` (uint): The subscription ID to cancel

**Returns:** `(ok true)` or error

**Authorization:** Subscription customer or merchant

#### reactivate-subscription
Reactivates a cancelled subscription.

**Parameters:**
- `subscription-id` (uint): The subscription ID to reactivate

**Returns:** `(ok true)` or error

**Authorization:** Subscription merchant only

#### set-platform-fee
Updates the platform fee percentage.

**Parameters:**
- `new-fee-percentage` (uint): New fee percentage (0-100)

**Returns:** `(ok true)` or error

**Authorization:** Contract owner only

### Read-Only Functions

#### get-subscription
Returns subscription details for a given subscription ID.

#### get-invoice
Returns invoice details for a given invoice ID.

#### get-reminder-schedule
Returns reminder schedule for a subscription and reminder index.

#### get-customer-subscription
Returns subscription ID for a customer at a specific index.

#### get-customer-subscription-count
Returns total number of subscriptions for a customer.

#### get-merchant-subscription
Returns subscription ID for a merchant at a specific index.

#### get-merchant-subscription-count
Returns total number of subscriptions for a merchant.

#### get-reminder-count
Returns total number of reminders for a subscription.

#### get-platform-fee-percentage
Returns the current platform fee percentage.

#### get-next-subscription-id
Returns the next subscription ID to be assigned.

#### get-next-invoice-id
Returns the next invoice ID to be assigned.

#### is-renewal-due
Checks if a subscription is due for renewal based on current block height.

#### should-send-reminder
Checks if a reminder should be sent for a subscription based on current block height.

## Deployment Guide

### Local Development (Clarinet)

1. Start a local Clarinet console:
```bash
clarinet console
```

2. Deploy the contract:
```clarity
(contract-call? .AutoRenew get-platform-fee-percentage)
```

### Testnet Deployment

1. Configure your testnet deployment in `Clarinet.toml`:
```toml
[project]
name = "AutoRenew"
```

2. Generate a deployment plan:
```bash
clarinet deployment generate --testnet
```

3. Apply the deployment:
```bash
clarinet deployment apply --testnet
```

### Mainnet Deployment

1. Ensure thorough testing on testnet is completed
2. Audit the contract code for security vulnerabilities
3. Generate mainnet deployment plan:
```bash
clarinet deployment generate --mainnet
```

4. Review and apply deployment:
```bash
clarinet deployment apply --mainnet
```

5. Verify contract on Stacks Explorer

## Security Notes

### Important Considerations

1. **Payment Authorization**: Customers must have sufficient STX balance to cover subscription payments plus platform fees. The contract does not pre-authorize payments.

2. **Block-Based Timing**: Renewal intervals are based on Stacks block heights, not wall-clock time. Block times average ~10 minutes but can vary.

3. **Retry Logic**: Failed payments increment retry counters. Monitor subscriptions closely to prevent unwanted cancellations.

4. **Platform Fees**: The platform fee (default 5%) is deducted from each successful payment. Ensure merchants account for this in their pricing.

5. **Immutable Contract Owner**: The contract owner is set to the deployer address at deployment and cannot be changed.

6. **No Refund Mechanism**: The contract does not include refund functionality. Implement refund logic in a separate contract or off-chain.

7. **Gas Costs**: Processing renewals and retries consume gas. Consider who bears these costs in your implementation.

### Best Practices

- **Test Thoroughly**: Test all subscription scenarios on testnet before mainnet deployment
- **Monitor Subscriptions**: Implement off-chain monitoring for due renewals and failed payments
- **Customer Communication**: Notify customers about upcoming renewals using the reminder system
- **Graceful Degradation**: Handle retry failures gracefully and communicate with customers
- **Fee Transparency**: Clearly communicate platform fees to merchants and customers
- **Access Control**: Verify authorization checks for all sensitive operations
- **Error Handling**: Always handle potential errors in client applications

### Audit Recommendations

Before production deployment, consider:
- Professional smart contract audit
- Formal verification of critical functions
- Penetration testing
- Economic attack vector analysis
- Front-running vulnerability assessment

## License

Specify your license here (e.g., MIT, Apache 2.0, etc.)

## Support

For issues, questions, or contributions, please contact the development team or open an issue in the repository.

## Acknowledgments

Built with Clarity for the Stacks blockchain ecosystem.
