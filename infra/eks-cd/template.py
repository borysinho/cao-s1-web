"""Render the CloudFormation stack for the GitHub Actions deploy jobs."""
import json
from pathlib import Path


REPOSITORIES = {
    "web": "cao-s1-web",
    "auth": "cao-s2-auth",
    "events": "cao-s3-events",
    "orders": "cao-s4-orders",
    "payments": "cao-s5-payments",
    "tickets": "cao-s6-tickets",
    "notifications": "cao-s7-notifications",
    "checkin": "cao-s8-checkin",
}


def ref(name):
    return {"Ref": name}


def get_att(name, attribute):
    return {"Fn::GetAtt": [name, attribute]}


def sub(value):
    return {"Fn::Sub": value}


def statements(*items):
    return {"Version": "2012-10-17", "Statement": list(items)}


def allow(actions, resource):
    return {"Effect": "Allow", "Action": actions, "Resource": resource}


def resource(kind, **properties):
    return {"Type": kind, "Properties": properties}


def template():
    code = Path(__file__).with_name("rollout.py").read_text()
    logs = [
        sub(f"arn:${{AWS::Partition}}:logs:${{AWS::Region}}:${{AWS::AccountId}}:log-group:/aws/lambda/entradasya-cd-{service}:*")
        for service in REPOSITORIES
    ]
    resources = {
        "RolloutSecurityGroup": resource(
            "AWS::EC2::SecurityGroup", GroupDescription="EntradasYa deployments to EKS",
            VpcId=ref("VpcId"), SecurityGroupEgress=[{
                "IpProtocol": "tcp", "FromPort": 443, "ToPort": 443,
                "DestinationSecurityGroupId": ref("ClusterSecurityGroup"),
            }],
        ),
        "EKSIngress": resource(
            "AWS::EC2::SecurityGroupIngress", GroupId=ref("ClusterSecurityGroup"),
            SourceSecurityGroupId=get_att("RolloutSecurityGroup", "GroupId"),
            IpProtocol="tcp", FromPort=443, ToPort=443,
        ),
        "RolloutRole": resource(
            "AWS::IAM::Role",
            AssumeRolePolicyDocument=statements({
                "Effect": "Allow", "Principal": {"Service": "lambda.amazonaws.com"}, "Action": "sts:AssumeRole",
            }),
            Policies=[{"PolicyName": "LambdaNetworkAndLogging", "PolicyDocument": statements(
                allow([
                    "ec2:CreateNetworkInterface", "ec2:DescribeNetworkInterfaces", "ec2:DescribeSubnets",
                    "ec2:DeleteNetworkInterface", "ec2:AssignPrivateIpAddresses", "ec2:UnassignPrivateIpAddresses",
                ], "*"),
                allow(["logs:CreateLogStream", "logs:PutLogEvents"], logs),
            )}],
        ),
        "RolloutAccess": resource(
            "AWS::EKS::AccessEntry", ClusterName=ref("Cluster"),
            PrincipalArn=get_att("RolloutRole", "Arn"), KubernetesGroups=["entradasya-github-cd"], Type="STANDARD",
        ),
    }
    for service, repository in REPOSITORIES.items():
        suffix = service.title()
        function = f"entradasya-cd-{service}"
        resources[f"Logs{suffix}"] = resource(
            "AWS::Logs::LogGroup", LogGroupName=f"/aws/lambda/{function}", RetentionInDays=14,
        )
        resources[f"Rollout{suffix}"] = resource(
            "AWS::Lambda::Function",
            FunctionName=function, Handler="index.handler", Runtime="python3.13", Timeout=360,
            Role=get_att("RolloutRole", "Arn"), Code={"ZipFile": {"Fn::FindInMap": ["Source", "Rollout", "Code"]}},
            VpcConfig={
                "SecurityGroupIds": [get_att("RolloutSecurityGroup", "GroupId")],
                "SubnetIds": ref("PrivateSubnets"),
            },
            Environment={"Variables": {
                "CLUSTER": ref("Cluster"), "EKS_ENDPOINT": ref("ClusterEndpoint"),
                "EKS_CA": ref("ClusterCA"), "DEPLOYMENT": service,
                "IMAGE_REPOSITORY": sub(
                    f"${{AWS::AccountId}}.dkr.ecr.${{AWS::Region}}.${{AWS::URLSuffix}}/entradasya/{service}"
                ),
            }},
        )
        resources[f"GitHub{suffix}"] = resource(
            "AWS::IAM::Role", RoleName=function, MaxSessionDuration=3600,
            AssumeRolePolicyDocument=statements({
                "Effect": "Allow", "Principal": {"Federated": ref("GitHubProvider")},
                "Action": "sts:AssumeRoleWithWebIdentity",
                "Condition": {"StringEquals": {
                    "token.actions.githubusercontent.com:aud": "sts.amazonaws.com",
                    "token.actions.githubusercontent.com:sub": f"repo:borysinho/{repository}:ref:refs/heads/development",
                }},
            }),
            Policies=[{"PolicyName": "PublishAndRollout", "PolicyDocument": statements(
                allow("ecr:GetAuthorizationToken", "*"),
                allow([
                    "ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer",
                    "ecr:DescribeImages", "ecr:InitiateLayerUpload", "ecr:UploadLayerPart",
                    "ecr:CompleteLayerUpload", "ecr:PutImage",
                ], sub(f"arn:${{AWS::Partition}}:ecr:${{AWS::Region}}:${{AWS::AccountId}}:repository/entradasya/{service}")),
                allow("lambda:InvokeFunction", get_att(f"Rollout{suffix}", "Arn")),
            )}],
        )
    return {
        "AWSTemplateFormatVersion": "2010-09-09",
        "Description": "Deploy EntradasYa from GitHub Actions through the private EKS endpoint",
        "Parameters": {key: {"Type": kind} for key, kind in {
            "Cluster": "String", "ClusterEndpoint": "String", "ClusterCA": "String",
            "VpcId": "AWS::EC2::VPC::Id", "ClusterSecurityGroup": "AWS::EC2::SecurityGroup::Id",
            "PrivateSubnets": "List<AWS::EC2::Subnet::Id>", "GitHubProvider": "String",
        }.items()},
        "Mappings": {"Source": {"Rollout": {"Code": code}}},
        "Resources": resources,
    }


if __name__ == "__main__":
    print(json.dumps(template(), separators=(",", ":")))
