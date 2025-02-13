# AWS deployment scripts

Practice scripts that deploy a Django app to AWS.

| Script | What it does |
| --- | --- |
| `awscli_deploy.bash` | Creates an RDS PostgreSQL database, points the Django settings at it, pushes the Docker image to ECR and launches an EC2 instance with an Elastic IP |
| `copilot_deploy.bat` | Deploys with AWS Copilot, with an RDS database in the private subnets |
| `dynamic lambda.bat` | Starts an ngrok tunnel to the local server and passes its URL to a test script |

## Before you run them

Set the secrets in your terminal. They are never stored in this repo.

```bash
export DB_MASTER_PASSWORD='your-password'
export AWS_ACCOUNT_ID='your-account-id'   # awscli_deploy.bash only
```

```bat
set "DB_MASTER_PASSWORD=your-password"
```

Use letters and numbers only in the password, because the scripts insert it with `sed`.

The scripts write the password into the Django settings file, so do not commit that file
or publish the image after running them. The database is created as publicly accessible,
which is fine for practice but not for production.
