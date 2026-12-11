# sample-r076-ops-agent-code-risk

This is a sample repository for an experiment, not production code. It is created and deleted by the R076 demo in [sample-reinvent-recap-2026](https://github.com/aws-samples/sample-reinvent-recap-2026) to show AWS Ops Agent code change risk analysis reviewing a pull request.

The potion shop is a CDK app (Python): one Lambda function (`get-potion`) that reads one DynamoDB table (`potions`), plus a CloudWatch alarm on the function's errors.

```bash
npx aws-cdk@2.1149.0 synth   # aws-cdk-lib 2.278.0 needs CDK CLI 2.1149.0 or later
```

`.aws-code-review.yaml` sets the review depth: static analysis by default, verification testing for pull requests into `main`.
