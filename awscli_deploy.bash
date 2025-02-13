#!/bin/bash

# Variables
APP_NAME="my-app"
ENV_NAME="test"
DB_INSTANCE_IDENTIFIER="private-testing"
DB_NAME="postgres"
DB_ENGINE="postgres"
DB_MASTER_USER="mfathy"
DB_MASTER_PASSWORD="${DB_MASTER_PASSWORD:?Set DB_MASTER_PASSWORD before running}"
AWS_ACCOUNT_ID="${AWS_ACCOUNT_ID:?Set AWS_ACCOUNT_ID before running}"
DB_INSTANCE_CLASS="db.t3.micro"
DB_ALLOCATED_STORAGE="20"
DB_SUBNET_GROUP_NAME="default-vpc-0b5c30b3cea2d052f"
DJANGO_SETTINGS_FILE="school/settings.py"
AWS_REGION="me-south-1"
LAUNCH_TEMPLATE_NAME="public-lunch-temp"
LAUNCH_TEMPLATE_VERSION="5"  

# Creating RDS database using AWS CLI
echo "Creating RDS database with AWS CLI..."
aws rds create-db-instance \
    --db-instance-identifier "$DB_INSTANCE_IDENTIFIER" \
    --allocated-storage "$DB_ALLOCATED_STORAGE" \
    --db-instance-class "$DB_INSTANCE_CLASS" \
    --engine "$DB_ENGINE" \
    --master-username "$DB_MASTER_USER" \
    --master-user-password "$DB_MASTER_PASSWORD" \
    --db-name "$DB_NAME" \
    --db-subnet-group-name "$DB_SUBNET_GROUP_NAME" \
    --publicly-accessible \
    --region "$AWS_REGION"

if [ $? -ne 0 ]; then
    echo "Failed to create the database. Exiting."
    exit 1
fi

# Wait for the database to become available
echo "Waiting for the database to become available..."
aws rds wait db-instance-available --db-instance-identifier "$DB_INSTANCE_IDENTIFIER" --region "$AWS_REGION"

if [ $? -ne 0 ]; then
    echo "Database creation failed or timed out. Exiting."
    exit 1
fi

# Fetching database endpoint
echo "Fetching database endpoint..."
DB_HOST=$(aws rds describe-db-instances \
    --db-instance-identifier "$DB_INSTANCE_IDENTIFIER" \
    --query "DBInstances[0].Endpoint.Address" \
    --output text \
    --region "$AWS_REGION")

# Updating Django settings file with the fetched database credentials
echo "Updating Django settings file with database credentials..."
sed -i "/DATABASES\s*=\s*{/,/}/c\DATABASES = {\n    'default': {\n        'ENGINE': 'django.db.backends.postgresql',\n        'NAME': '$DB_NAME',\n        'USER': '$DB_MASTER_USER',\n        'PASSWORD': '$DB_MASTER_PASSWORD',\n        'HOST': '$DB_HOST',\n        'PORT': 5432\n    }\n" "$DJANGO_SETTINGS_FILE"

if [ $? -ne 0 ]; then
    echo "Failed to update Django settings. Exiting."
    exit 1
fi

echo "Allocating Elastic IP..."
EIP_ALLOCATE_OUTPUT=$(aws ec2 allocate-address --region "$AWS_REGION")

if [ $? -ne 0 ]; then
    echo "Failed to allocate Elastic IP. Exiting."
    exit 1
fi

ELASTIC_IP=$(echo "$EIP_ALLOCATE_OUTPUT" | jq -r '.PublicIp')

if [ "$ELASTIC_IP" == "null" ]; then
    echo "Failed to get Elastic IP. Exiting."
    exit 1
fi

echo "Elastic IP allocated: $ELASTIC_IP"

sed -i -E "s/(ALLOWED_HOSTS\s*=\s*)\[[^]]*\]/\1\['$ELASTIC_IP', '127.0.0.1'\]/" "$DJANGO_SETTINGS_FILE"

#logging in to aws ecr to push new docker artificat with updated database settings
echo "logging in to aws ecr "
aws ecr get-login-password --region me-south-1 | docker login --username AWS --password-stdin ${AWS_ACCOUNT_ID}.dkr.ecr.me-south-1.amazonaws.com

if [ $? -ne 0 ]; then
    echo "Failed to log in to aws ecr"
    exit 1
fi

# bulding docker image with new database creditionals
echo "buliding docker image "
docker build -t posttrial:public_image .

if [ $? -ne 0 ]; then
    echo "Failed to build docker image"
    exit 1
fi

#tagging the docker image
echo "tagging docker image "
docker tag posttrial:public_image ${AWS_ACCOUNT_ID}.dkr.ecr.me-south-1.amazonaws.com/posttrial:public_image

if [ $? -ne 0 ]; then
    echo "Failed to tag docker image. Exiting."
    exit 1
fi

#pushing the docker image to aws ecr
echo "pushing docker image "
docker push ${AWS_ACCOUNT_ID}.dkr.ecr.me-south-1.amazonaws.com/posttrial:public_image

if [ $? -ne 0 ]; then
    echo "failed to push docker image. Exiting."
    exit 1
fi

#launching an ec2 instance to run the docker image on
echo "Launching EC2 instance from launch template version $LAUNCH_TEMPLATE_VERSION..."
INSTANCE_DETAILS=$(aws ec2 run-instances \
    --region "$AWS_REGION" \
    --launch-template "LaunchTemplateName=$LAUNCH_TEMPLATE_NAME,Version=$LAUNCH_TEMPLATE_VERSION" \
    --count 1)

if [ $? -ne 0 ]; then
    echo "Failed to launch EC2 instance. Exiting."
    exit 1
fi

INSTANCE_ID=$(echo "$INSTANCE_DETAILS" | jq -r '.Instances[0].InstanceId')

if [ -z "$INSTANCE_ID" ]; then
    echo "Failed to retrieve instance ID. Exiting."
    exit 1
fi

echo "Associating Elastic IP with EC2 instance..."
aws ec2 associate-address --instance-id "$INSTANCE_ID" --public-ip "$ELASTIC_IP" --region "$AWS_REGION"


echo "EC2 instance launched successfully from launch template version $LAUNCH_TEMPLATE_VERSION!"

echo "Database setup completed and Django settings updated successfully!"
