# R079 prompts

## 1. Investigate (scripted)

`scripts/run_agent.sh investigate --yes-spend` opens the investigation in the **lead** space with this title and description:

> **r079-checkout-errors: checkout is returning errors**
> CloudWatch alarm r079-checkout-errors is in ALARM in us-east-1. The checkout API (Lambda r079-checkout-api) is failing. You are the incident commander. The checkout team space (r079-checkout-team) owns the checkout API. The payments team space (r079-payments-team) owns the payments queue r079-payments and its consumer r079-payments-consumer. Engage the owning team's space for what it owns, and report the root cause and which team owns the fix.

In the web app you can start the same investigation from the lead space: **Investigations > Start investigation**. Naming the owning spaces in the description is what makes the routing predictable; the agent still decides.

## 2. Agent instructions for the lead (web app, optional)

Ops Agent web app > Agents > global instructions of the lead space:

> Checkout and payments are owned by the checkout team and payments team Agent Spaces. When an incident touches either, engage the owning team's space and wait for its findings before you conclude.

## 3. Follow-up in the lead's investigation (web app)

> Which team owns the fix, and what did each team's space find?

Keep prompts short: every second of agent time is billed in the space that works.
