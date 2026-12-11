# Demo script template

Copy this file to `demo-script.md` in the demo folder and fill it in. Write it for a presenter who has not seen the demo before. Keep commands exact and say what the audience should see.

---

# R<id> <Release name>: demo script

**Length:** <N> minutes live (<M> minutes setup beforehand)   **Audience:** <who it suits>   **Format:** booth / live demo / workshop

## The point (say this first)

One or two sentences: what the release is and what the audience will see that proves why it matters to a customer.

## Before you present

### What must be running or signed in

| Need | Check with | Expected |
|---|---|---|
| Docker running (if the demo uses the Emulator) | `docker info` | Server section prints, no error |
| AWS signed in (only for real-AWS steps) | `aws sts get-caller-identity --profile <name>` | Your account ID |
| Region / preview access / quotas | <how to check> | <expected> |
| Tools (Node, AWS CLI v2, ...) | `node --version`, `aws --version` | <versions> |

### Setup (do this 10 minutes before, not on stage)

1. Commands to prepare (clone, config, first run, image build...).
2. A dry run: `<command>`. It should finish with `<expected line>`.
3. Open the terminals / browser tabs listed under "Screen layout".

### Screen layout

Which windows to have open, their order, font size.

## The demo

| Time | Step | Say | Run | You should see |
|---|---|---|---|---|
| 0:00 | Open | ... | | |
| 0:30 | ... | ... | `command` | expected output |

## Talking points

* The "so what" for a customer, in plain words.
* One concrete use case people can picture.
* Things to know (preview status, Region availability, limits), framed as things to plan for.

## Reset between runs

Exact commands to return to a clean state (stop containers, delete resources, clear files).

## Teardown (after the event)

Exact commands to remove everything the demo created, including anything in a real AWS account. Cost if left running.

## If something goes wrong

| Symptom | Likely cause | Fix |
|---|---|---|
| | | |

## Questions you may get

* Question, short answer, link to docs.
