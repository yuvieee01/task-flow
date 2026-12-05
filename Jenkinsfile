pipeline {
  agent any

  options {
    disableConcurrentBuilds()
    timestamps()
  }

  parameters {
    string(name: 'AWS_REGION', defaultValue: 'ap-south-1', description: 'Region containing the EC2 key pair and deployment resources')
    string(name: 'EC2_KEY_PAIR_NAME', defaultValue: 'taskflow-demo', description: 'Existing EC2 key pair name in AWS_REGION')
    string(name: 'SSH_ALLOWED_CIDR', defaultValue: '', description: 'Public IPv4 CIDR of the Jenkins host, including /32')
  }

  environment {
    JENKINS_WORKSPACE_VOLUME = 'taskflow-jenkins-workspace'
    TERRAFORM_IMAGE = 'hashicorp/terraform:1.9.8'
    NODE_IMAGE = 'node:22-alpine'
    AWS_CLI_IMAGE = 'public.ecr.aws/aws-cli/aws-cli:2.27.41'
  }

  stages {
    stage('Dependency audit') {
      steps {
        script {
          env.WORKSPACE_DIR = sh(script: 'basename "$WORKSPACE"', returnStdout: true).trim()
        }
        sh '''
          docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp \
            -v "$JENKINS_WORKSPACE_VOLUME:/workspace" \
            -w "/workspace/$WORKSPACE_DIR/backend" "$NODE_IMAGE" \
            sh -ec 'npm ci && npm audit --omit=dev --audit-level=high'
          docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp \
            -v "$JENKINS_WORKSPACE_VOLUME:/workspace" \
            -w "/workspace/$WORKSPACE_DIR/frontend" "$NODE_IMAGE" \
            sh -ec 'npm ci && npm audit --audit-level=high'
        '''
      }
    }

    stage('Validate Terraform') {
      steps {
        sh '''
          docker run --rm \
            -v "$JENKINS_WORKSPACE_VOLUME:/workspace" \
            -w "/workspace/$WORKSPACE_DIR/infra" "$TERRAFORM_IMAGE" fmt -check -recursive
          docker run --rm \
            -v "$JENKINS_WORKSPACE_VOLUME:/workspace" \
            -w "/workspace/$WORKSPACE_DIR/infra" "$TERRAFORM_IMAGE" init -backend=false -input=false
          docker run --rm \
            -v "$JENKINS_WORKSPACE_VOLUME:/workspace" \
            -w "/workspace/$WORKSPACE_DIR/infra" "$TERRAFORM_IMAGE" validate
        '''
      }
    }

    stage('Provision AWS and push images') {
      steps {
        withCredentials([[$class: 'AmazonWebServicesCredentialsBinding', credentialsId: 'taskflow-aws']]) {
          sh '''
            set -eu
            export AWS_DEFAULT_REGION="$AWS_REGION"
            if [ -z "$SSH_ALLOWED_CIDR" ]; then
              echo 'Set SSH_ALLOWED_CIDR to the Jenkins host public IPv4 CIDR, for example 203.0.113.10/32.'
              exit 1
            fi

            export TF_VAR_aws_region="$AWS_REGION"
            export TF_VAR_ec2_key_pair_name="$EC2_KEY_PAIR_NAME"
            export TF_VAR_ssh_allowed_cidr="$SSH_ALLOWED_CIDR"
            docker run --rm \
              -e AWS_ACCESS_KEY_ID -e AWS_SECRET_ACCESS_KEY -e AWS_SESSION_TOKEN \
              -e AWS_REGION -e AWS_DEFAULT_REGION \
              -e TF_VAR_aws_region -e TF_VAR_ec2_key_pair_name -e TF_VAR_ssh_allowed_cidr \
              -v "$JENKINS_WORKSPACE_VOLUME:/workspace" \
              -w "/workspace/$WORKSPACE_DIR/infra" "$TERRAFORM_IMAGE" init -input=false
            docker run --rm \
              -e AWS_ACCESS_KEY_ID -e AWS_SECRET_ACCESS_KEY -e AWS_SESSION_TOKEN \
              -e AWS_REGION -e AWS_DEFAULT_REGION \
              -e TF_VAR_aws_region -e TF_VAR_ec2_key_pair_name -e TF_VAR_ssh_allowed_cidr \
              -v "$JENKINS_WORKSPACE_VOLUME:/workspace" \
              -w "/workspace/$WORKSPACE_DIR/infra" "$TERRAFORM_IMAGE" apply -input=false -auto-approve

            AWS_ACCOUNT_ID="$(docker run --rm \
              -e AWS_ACCESS_KEY_ID -e AWS_SECRET_ACCESS_KEY -e AWS_SESSION_TOKEN \
              -e AWS_REGION -e AWS_DEFAULT_REGION "$AWS_CLI_IMAGE" \
              sts get-caller-identity --query Account --output text)"
            [ -n "$AWS_ACCOUNT_ID" ] || { echo 'Unable to determine AWS account ID.'; exit 1; }
            export AWS_ACCOUNT_ID
            export IMAGE_TAG="$(git rev-parse --short=7 HEAD)-$BUILD_NUMBER"
            export ECR_REGISTRY="$AWS_ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com"
            export BACKEND_IMAGE="$ECR_REGISTRY/taskflow-backend:$IMAGE_TAG"
            export FRONTEND_IMAGE="$ECR_REGISTRY/taskflow-frontend:$IMAGE_TAG"

            docker run --rm \
              -e AWS_ACCESS_KEY_ID -e AWS_SECRET_ACCESS_KEY -e AWS_SESSION_TOKEN \
              -e AWS_REGION -e AWS_DEFAULT_REGION "$AWS_CLI_IMAGE" \
              ecr get-login-password --region "$AWS_REGION" \
              | docker login --username AWS --password-stdin "$ECR_REGISTRY"

            docker buildx build --platform linux/amd64 --load -t "$BACKEND_IMAGE" ./backend
            docker buildx build --platform linux/amd64 --load -t "$FRONTEND_IMAGE" ./frontend
            docker push "$BACKEND_IMAGE"
            docker push "$FRONTEND_IMAGE"

            echo "$BACKEND_IMAGE" > "$WORKSPACE/.taskflow-backend-image"
            echo "$FRONTEND_IMAGE" > "$WORKSPACE/.taskflow-frontend-image"
            echo "$AWS_ACCOUNT_ID" > "$WORKSPACE/.taskflow-aws-account-id"
            docker run --rm \
              -e AWS_ACCESS_KEY_ID -e AWS_SECRET_ACCESS_KEY -e AWS_SESSION_TOKEN \
              -e AWS_REGION -e AWS_DEFAULT_REGION \
              -v "$JENKINS_WORKSPACE_VOLUME:/workspace" \
              -w "/workspace/$WORKSPACE_DIR/infra" "$TERRAFORM_IMAGE" output -raw instance_public_ip \
              > "$WORKSPACE/.taskflow-ec2-ip"
          '''
        }
      }
    }

    stage('Deploy to EC2') {
      steps {
        script {
          env.EC2_HOST = readFile("${env.WORKSPACE}/.taskflow-ec2-ip").trim()
          env.BACKEND_IMAGE = readFile("${env.WORKSPACE}/.taskflow-backend-image").trim()
          env.FRONTEND_IMAGE = readFile("${env.WORKSPACE}/.taskflow-frontend-image").trim()
          env.AWS_ACCOUNT_ID = readFile("${env.WORKSPACE}/.taskflow-aws-account-id").trim()
        }
        withCredentials([sshUserPrivateKey(credentialsId: 'taskflow-ec2-ssh', keyFileVariable: 'SSH_KEY')]) {
          sh '''
            set -eu
            DEPLOY_KEY="$WORKSPACE/.taskflow-deploy-key"
            DEPLOY_ENV="$WORKSPACE/.taskflow-deploy.env"
            KNOWN_HOSTS="$WORKSPACE/.taskflow-known-hosts"
            cp "$SSH_KEY" "$DEPLOY_KEY"
            chmod 600 "$DEPLOY_KEY"
            trap 'rm -f "$DEPLOY_KEY" "$DEPLOY_ENV" "$WORKSPACE/.taskflow-backend-image" "$WORKSPACE/.taskflow-frontend-image" "$WORKSPACE/.taskflow-aws-account-id" "$WORKSPACE/.taskflow-ec2-ip" "$KNOWN_HOSTS"' EXIT

            printf 'BACKEND_IMAGE=%s\nFRONTEND_IMAGE=%s\nAPP_PORT=80\n' \
              "$BACKEND_IMAGE" "$FRONTEND_IMAGE" > "$DEPLOY_ENV"

            docker run --rm -e EC2_HOST -e WORKSPACE_DIR -e AWS_REGION -e AWS_ACCOUNT_ID \
              -v "$JENKINS_WORKSPACE_VOLUME:/workspace" alpine:3.20 sh -ec '
                apk add --no-cache openssh-client
                key="/workspace/$WORKSPACE_DIR/.taskflow-deploy-key"
                known="/workspace/$WORKSPACE_DIR/.taskflow-known-hosts"
                chown 0:0 "$key"
                chmod 600 "$key"
                ssh_opts="-i $key -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=$known"
                ready=false
                for attempt in $(seq 1 36); do
                  if ssh $ssh_opts "ec2-user@$EC2_HOST" "docker compose version" >/dev/null 2>&1; then
                    ready=true
                    break
                  fi
                  sleep 10
                done
                [ "$ready" = true ] || { echo "EC2 Docker setup did not become ready in time"; exit 1; }
                ssh $ssh_opts "ec2-user@$EC2_HOST" "mkdir -p ~/taskflow"
                scp $ssh_opts "/workspace/$WORKSPACE_DIR/compose.yaml" "ec2-user@$EC2_HOST:taskflow/compose.yaml"
                scp $ssh_opts "/workspace/$WORKSPACE_DIR/.taskflow-deploy.env" "ec2-user@$EC2_HOST:taskflow/deploy.env"
                ssh $ssh_opts "ec2-user@$EC2_HOST" "cd ~/taskflow && aws ecr get-login-password --region $AWS_REGION | docker login --username AWS --password-stdin $AWS_ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com && docker compose --env-file deploy.env pull && docker compose --env-file deploy.env up -d --no-build"
              '
          '''
        }
      }
    }
  }
}
