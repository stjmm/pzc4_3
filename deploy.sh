#!/usr/bin/env bash

APP_NAME="factors-app"
KEY_NAME="vockey"
BINARY_FILE="./z4_1_webservice"
export AWS_DEFAULT_REGION=us-east-1

if ! command -v jq &> /dev/null; then
    echo "jq nie jest zainstalowane. Zainstaluj program jq."
    exit 1
fi

VPC_ID=$(aws ec2 describe-vpcs --filters Name=isDefault,Values=true --query "Vpcs[0].VpcId" --output text)

SUBNETS_RAW=$(aws ec2 describe-subnets --filters Name=vpc-id,Values=$VPC_ID --query "Subnets[*].SubnetId" --output text)
SUBNETS_LIST=$(echo $SUBNETS_RAW | tr ' ' ',')
LB_SUBNETS_LIST=$(echo $SUBNETS_RAW)
BUCKET_NAME="factors-storage-$(date +%s)"
echo "Tworzenie S3: $BUCKET_NAME"
aws s3 mb s3://$BUCKET_NAME > /dev/null
aws s3 cp $BINARY_FILE s3://$BUCKET_NAME/factors > /dev/null

echo "Security Groups..."
LB_SG_ID=$(aws ec2 describe-security-groups --filters Name=group-name,Values=${APP_NAME}-lb-sg --query "SecurityGroups[0].GroupId" --output text)
if [ -z "$LB_SG_ID" ] || [ "$LB_SG_ID" == "None" ]; then
    LB_SG_ID=$(aws ec2 create-security-group --group-name ${APP_NAME}-lb-sg --description "SG for LB" --vpc-id $VPC_ID --output text)
    aws ec2 authorize-security-group-ingress --group-id $LB_SG_ID --protocol tcp --port 80 --cidr 0.0.0.0/0 2>/dev/null
fi

INST_SG_ID=$(aws ec2 describe-security-groups --filters Name=group-name,Values=${APP_NAME}-inst-sg --query "SecurityGroups[0].GroupId" --output text)
if [ -z "$INST_SG_ID" ] || [ "$INST_SG_ID" == "None" ]; then
    INST_SG_ID=$(aws ec2 create-security-group --group-name ${APP_NAME}-inst-sg --description "SG for Inst" --vpc-id $VPC_ID --output text)
    aws ec2 authorize-security-group-ingress --group-id $INST_SG_ID --protocol tcp --port 8080 --source-group $LB_SG_ID 2>/dev/null
    aws ec2 authorize-security-group-ingress --group-id $INST_SG_ID --protocol tcp --port 22 --cidr 0.0.0.0/0 2>/dev/null
fi

cat <<EOF > user_data_script.sh
#!/bin/bash
aws s3 cp s3://$BUCKET_NAME/factors /home/ec2-user/factors
chmod +x /home/ec2-user/factors
chown ec2-user:ec2-user /home/ec2-user/factors
cat <<EOT > /etc/systemd/system/factors.service
[Unit]
Description=Factors Web Service
After=network.target
[Service]
Type=simple
User=ec2-user
ExecStart=/home/ec2-user/factors
Restart=always
Environment=PORT=8080
[Install]
WantedBy=multi-user.target
EOT
systemctl daemon-reload
systemctl enable factors
systemctl start factors
EOF
USER_DATA_B64=$(base64 -w 0 user_data_script.sh)
rm user_data_script.sh

echo "Launch Template..."
aws ec2 delete-launch-template --launch-template-name ${APP_NAME}-lt 2>/dev/null

AMI_ID=$(aws ec2 describe-images --owners amazon --filters "Name=name,Values=al2023-ami-2023.*-x86_64" --query "sort_by(Images, &CreationDate)[-1].ImageId" --output text)

cat <<EOF > lt-config.json
{
    "ImageId": "$AMI_ID",
    "InstanceType": "t3.micro",
    "KeyName": "$KEY_NAME",
    "SecurityGroupIds": ["$INST_SG_ID"],
    "UserData": "$USER_DATA_B64",
    "IamInstanceProfile": { "Name": "LabInstanceProfile" }
}
EOF

aws ec2 create-launch-template --launch-template-name ${APP_NAME}-lt --launch-template-data file://lt-config.json > /dev/null
rm lt-config.json

echo "Load Balancer..."
TG_ARN=$(aws elbv2 create-target-group --name ${APP_NAME}-tg --protocol HTTP --port 8080 --vpc-id $VPC_ID --health-check-path "/factors/10" --query "TargetGroups[0].TargetGroupArn" --output text)
LB_ARN=$(aws elbv2 create-load-balancer --name ${APP_NAME}-lb --subnets $LB_SUBNETS_LIST --security-groups $LB_SG_ID --query "LoadBalancers[0].LoadBalancerArn" --output text)

aws elbv2 wait load-balancer-available --load-balancer-arns $LB_ARN
aws elbv2 create-listener --load-balancer-arn $LB_ARN --protocol HTTP --port 80 --default-actions Type=forward,TargetGroupArn=$TG_ARN > /dev/null
LB_DNS=$(aws elbv2 describe-load-balancers --load-balancer-arns $LB_ARN --query "LoadBalancers[0].DNSName" --output text)

echo "Auto Scaling Group..."
aws autoscaling create-auto-scaling-group \
    --auto-scaling-group-name ${APP_NAME}-asg \
    --launch-template LaunchTemplateName=${APP_NAME}-lt \
    --min-size 2 --max-size 5 --desired-capacity 2 \
    --vpc-zone-identifier "$SUBNETS_LIST" \
    --target-group-arns $TG_ARN

echo "Polityka skalowania..."
aws autoscaling put-scaling-policy \
    --auto-scaling-group-name ${APP_NAME}-asg \
    --policy-name cpu-scaling \
    --policy-type TargetTrackingScaling \
    --target-tracking-configuration "{\"PredefinedMetricSpecification\":{\"PredefinedMetricType\":\"ASGAverageCPUUtilization\"},\"TargetValue\":40.0}"

echo "------------------------ SUKCES! ------------------------------"
echo "URL: http://$LB_DNS"
