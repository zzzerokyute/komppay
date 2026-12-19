# Security

komppay has no live deployment. This file is how to report a vulnerability in the contract and its tests. It is not a security audit.

## Supported versions

There is no deployed instance of this contract. Fixes land on the latest `devel` branch. Older tags are not supported.

## Reporting

Use either private channel:

- email [security@kompyutah.com](mailto:security@kompyutah.com)
- GitHub private vulnerability reporting: open this repository's [Security tab](https://github.com/zzzerokyute/komppay/security) and choose "Report a vulnerability"

Please do not open a public issue, pull request, or social post for a vulnerability.

Include:

- the function or test
- steps to reproduce
- the impact
- a proof of concept
- a contact address for follow-up
- whether you want credit

## Response

We aim to acknowledge a report within 72 hours, give an initial assessment within 7 days, and send updates as a fix progresses.

Please wait to publish until a fix ships or 90 days have passed, whichever comes first, unless we agree on a different time.

There is no paid bug bounty. If you ask for credit, we will name you in the release notes.

## In scope

- the contract in this repository
- the tests in this repository
- the owner key, and a price or burn share it sets

The owner can change only the monthly price and the burn share. Each change waits 48 hours. The price stays between half and double the current price. The burn share stays from 0% through 10%. The deploy script sets it to 0. The owner cannot withdraw tokens and cannot upgrade the contract. A leaked or compromised owner key is in scope.

The treasury address is immutable and fixed at deploy. Splitting the treasury and the owner into two Safes later requires a new deployment for the treasury side. The owner can still move with the two-step transfer.

The target treasury allocation, meaning how the Safe spends what it receives, is Safe policy. The contract does not enforce it.

## Out of scope

- the KOMP token itself
- social engineering or phishing
- denial of service
- automated scans that degrade a service

## Testing

Do not run automated scans that degrade a service. Check the contract locally with the commands in the README.

## Safe harbor

Good-faith research that follows this policy is authorized. We will not pursue legal action for that research, and we will treat it as authorized under anti-hacking laws to the extent we can.
