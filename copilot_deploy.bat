@echo off
setlocal

rem ...the password comes from the environment, never from this file
if not defined DB_MASTER_PASSWORD (
    echo Set DB_MASTER_PASSWORD before running
    exit /b 1
)

rem ...init app
echo initiating app 
copilot app init jumper

rem ...init env
echo initiating environment
copilot env init --name jump --profile default --default-config

rem ...deploy env
echo deploying environment
copilot env deploy --name jump

rem ...init svc
echo initiating service
copilot svc init --name mario --svc-type "Load Balanced Web Service" --dockerfile ./dockerfile

rem ...disabling migration until database creation
echo disabling migartions during build 
sed -i "/RUN python manage.py migrate/c\#RUN python manage.py migrate" "dockerfile"

rem ...deploy svc
echo deploying service
copilot svc deploy --name mario --env jump

rem ...get private subnets
echo getting private subnets ids

rem ...get private subnet id1
echo getting private subnet1 id
for /f "delims=" %%i in ('copilot env show --name jump --json ^| jq -r ".environmentVPC.privateSubnetIDs[0]"') do set SUBNET_ID1=%%i
echo got %SUBNET_ID1%

rem ...get second private subnet id
echo getting private subnet2 id
for /f "delims=" %%i in ('copilot env show --name jump --json ^| jq -r ".environmentVPC.privateSubnetIDs[1]"') do set SUBNET_ID2=%%i
echo got %SUBNET_ID2%

rem ...get public route table
echo getting public route table physical id
for /f "delims=" %%i in ('copilot env show --name jump --json --resources ^| jq -r ".resources[] | select(.logicalID==\"PublicRouteTable\").physicalID"') do set public_route=%%i
echo got %public_route%

rem ...get vpc id
echo getting vpc physical id
for /f "delims=" %%i in ('copilot env show --name jump --json --resources ^| jq -r ".environmentVPC.id"') do set vpcID=%%i
echo got %vpcID%

rem ...get private route table
echo getting private route table physical id
for /f "delims=" %%i in ('aws ec2 describe-route-tables --query "RouteTables[*].{RouteTableId:RouteTableId,VpcId:VpcId}" ^| jq -r ".[] | select(.VpcId==\"%vpcid%\") | select(.RouteTableId!=\"%public_route%\").RouteTableId"') do set private_route=%%i
echo got %private_route%

rem ...get security group id
echo getting security group id
for /f "delims=" %%i in ('copilot env show --name jump --resources --json ^| jq -r ".resources[] | select(.logicalID==\"EnvironmentSecurityGroup\") | .physicalID"') do set sec=%%i 
echo got %sec%

rem ...give private subnets temproray connection until deployment
echo giving private subnets temproray connection until deployment
aws ec2 associate-route-table --subnet-id %SUBNET_ID1% --route-table-id %public_route%   
aws ec2 associate-route-table --subnet-id %SUBNET_ID2% --route-table-id %public_route%  

rem ...create rds subnetgroup
echo deleting rds subnet group 
aws rds delete-db-subnet-group --db-subnet-group-name my-privates-subnet-group

rem ...create rds subnetgroup
echo create private rds subnetgroup for database
aws rds create-db-subnet-group --db-subnet-group-name my-privates-subnet-group --db-subnet-group-description "Private subnet group for RDS"  --subnet-ids %SUBNET_ID1% %SUBNET_ID2% --region me-south-1 > subnetgroud.txt

rem ...create rds database
echo creating rds database
aws rds create-db-instance --db-instance-identifier "privates-test" --allocated-storage "20" --db-instance-class "db.t3.micro" --engine "postgres" --master-username "mfathy" --master-user-password "%DB_MASTER_PASSWORD%" --db-name "postgres" --db-subnet-group-name "my-privates-subnet-group" --vpc-security-group-ids %sec% --publicly-accessible --region "me-south-1" > data.txt

rem ...wait for database to become available
echo waiting for rds database to become available
aws rds wait db-instance-available --db-instance-identifier "privates-test" --region "me-south-1"

rem ...get dbhost
echo getting dbhost
for /f "tokens=*" %%i in ('aws rds describe-db-instances --db-instance-identifier "privates-test" --query "DBInstances[0].Endpoint.Address" --output text --region "me-south-1"') do set DB_HOST=%%i

rem ...update django settings file
echo updating django settings file
sed -i "/DATABASES\s*=\s*{/,/}/c\DATABASES = {\n    'default': {\n        'ENGINE': 'django.db.backends.postgresql',\n        'NAME': 'postgres',\n        'USER': 'mfathy',\n        'PASSWORD': '%DB_MASTER_PASSWORD%',\n        'HOST': '%DB_HOST%',\n        'PORT': 5432\n    }\n" "school/settings.py"


rem ...get dns for website to update allowed hosts
echo get dns for website to update allowed hosts
for /f "delims=" %%i in ('copilot svc show --json ^| jq -r ".variables[] | select(.name==\"COPILOT_LB_DNS\")".value') do set dns=%%i

rem ...update allowed hosts in django settings file
echo updating allowed hosts in django settings file
sed -i -E "s/(ALLOWED_HOSTS\s*=\s*)\[[^]]*\]/\1\['%dns%',gethostbyname(gethostname()),'127.0.0.1'\]/" "school/settings.py"

rem ...allow outside connection until deployment
echo allowing outside connection until deployment
aws ec2 authorize-security-group-ingress --group-id %sec% --protocol all --port all --cidr 0.0.0.0/0 | jq -r ."SecurityGroupRules[0].SecurityGroupRuleArn"

rem ...enabling migration 
echo enabling migartions during build 
sed -i "/#RUN python manage.py migrate/c\RUN python manage.py migrate" "dockerfile"

rem ...redeploy svc
echo redeploy svc
copilot svc deploy --name mario --env jump

rem ...close outside connection
echo closing outside connection
aws ec2 revoke-security-group-ingress --group-id %sec% --protocol all --port all --cidr 0.0.0.0/0

rem ...get route table association for private subnet
echo getting route table association for private subnet
for /f "delims=" %%i in ('aws ec2 describe-route-tables --filters "Name=association.subnet-id,Values=%SUBNET_ID1%" ^| jq -r ".RouteTables[0].Associations[] | select(.SubnetId==\"%SUBNET_ID1%\").RouteTableAssociationId"') do set rtb-asoc1=%%i
for /f "delims=" %%i in ('aws ec2 describe-route-tables --filters "Name=association.subnet-id,Values=%SUBNET_ID1%" ^| jq -r ".RouteTables[0].Associations[] | select(.SubnetId==\"%SUBNET_ID2%\").RouteTableAssociationId"') do set rtb-asoc2=%%i

rem ...remove the internet connection for the private subnets
echo removing the internet connection for the private subnets
aws ec2 disassociate-route-table --association-id %rtb-asoc1%
aws ec2 disassociate-route-table --association-id %rtb-asoc2%

rem ...connect the private subnets to the private route table for inner vpc connections
echo connecting the private subnets to the private route table for inner vpc connections
aws ec2 associate-route-table --subnet-id %SUBNET_ID1% --route-table-id %private_route%   
aws ec2 associate-route-table --subnet-id %SUBNET_ID2% --route-table-id %private_route%  

echo the service is deployed at http=//%dns%
