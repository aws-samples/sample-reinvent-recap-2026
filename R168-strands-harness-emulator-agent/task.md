Set up a small order-processing backend, then prove it works.

1. Check you are on the AWS Emulator: `aws sts get-caller-identity` must report account 000000000000.
   If it reports any other account, stop and say so.
2. Create an S3 bucket named `demo-harness-{RUN_ID}`.
3. Create a DynamoDB table named `demo-harness-orders-{RUN_ID}` with partition key `orderId` (string)
   and on-demand billing. Wait until it is ACTIVE, then put 5 sample orders in it, each with
   `orderId`, `customer`, `item` and `amount`.
4. Create an SQS queue named `demo-harness-events-{RUN_ID}` and send one message per order, with the
   order as the JSON body.
5. Write `report.md` here: a short table of the resources you created, how many items and messages
   each holds (read the counts back from the services, do not just repeat what you wrote), and
   the commands you used. Upload it to the bucket as `report.md`.
6. Finish with a two-line summary.
