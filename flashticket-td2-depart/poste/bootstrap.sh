set -euo pipefail
export AWS_ENDPOINT_URL="${AWS_ENDPOINT_URL:-http://localhost:4566}" AWS_ACCESS_KEY_ID="${AWS_ACCESS_KEY_ID:-test}" AWS_SECRET_ACCESS_KEY="${AWS_SECRET_ACCESS_KEY:-test}" AWS_DEFAULT_REGION="${AWS_DEFAULT_REGION:-eu-west-3}"

aws() { command aws --endpoint-url "$AWS_ENDPOINT_URL" "$@"; }

# ---------------------------------------------------------------- SQS
echo "== SQS : DLQ flashticket-orders-dlq"
DLQ_URL=$(aws sqs create-queue \
  --queue-name flashticket-orders-dlq \
  --query QueueUrl --output text)
DLQ_ARN=$(aws sqs get-queue-attributes \
  --queue-url "$DLQ_URL" --attribute-names QueueArn \
  --query Attributes.QueueArn --output text)

echo "== SQS : file principale flashticket-orders (visibilité 60 s, 3 réceptions max puis DLQ)"
# RedrivePolicy est une chaîne JSON rangée DANS le JSON des attributs : ses guillemets sont échappés (\").
REDRIVE="{\\\"deadLetterTargetArn\\\":\\\"$DLQ_ARN\\\",\\\"maxReceiveCount\\\":\\\"3\\\"}"
ATTRS="{\"VisibilityTimeout\":\"60\",\"RedrivePolicy\":\"$REDRIVE\"}"
QUEUE_URL=$(aws sqs create-queue --queue-name flashticket-orders \
  --attributes "$ATTRS" \
  --query QueueUrl --output text)

# ---------------------------------------------------------------- DynamoDB
table_exists() { aws dynamodb describe-table --table-name "$1" >/dev/null 2>&1; }

echo "== DynamoDB : table orders (clé orderId)"
if table_exists orders; then echo "   déjà présente"; else
  aws dynamodb create-table \
    --table-name orders \
    --attribute-definitions AttributeName=orderId,AttributeType=S \
    --key-schema AttributeName=orderId,KeyType=HASH \
    --billing-mode PAY_PER_REQUEST >/dev/null
fi

echo "== DynamoDB : table idempotency (clé pk, TTL sur ttl)"
if table_exists idempotency; then echo "   déjà présente"; else
  aws dynamodb create-table \
    --table-name idempotency \
    --attribute-definitions AttributeName=pk,AttributeType=S \
    --key-schema AttributeName=pk,KeyType=HASH \
    --billing-mode PAY_PER_REQUEST >/dev/null
fi
aws dynamodb wait table-exists --table-name orders
aws dynamodb wait table-exists --table-name idempotency
aws dynamodb update-time-to-live \
  --table-name idempotency \
  --time-to-live-specification Enabled=true,AttributeName=ttl >/dev/null 2>&1 \
  || echo "   TTL déjà activé"

# ---------------------------------------------------------------- Kinesis
echo "== Kinesis : stream flashticket-sales (1 shard)"
if aws kinesis describe-stream-summary --stream-name flashticket-sales >/dev/null 2>&1; then
  echo "   déjà présent"
else
  aws kinesis create-stream \
    --stream-name flashticket-sales \
    --shard-count 1
fi
aws kinesis wait stream-exists --stream-name flashticket-sales

# ---------------------------------------------------------------- Récapitulatif
echo
echo "File     : $QUEUE_URL"
echo "DLQ      : $DLQ_URL"
aws sqs get-queue-attributes --queue-url "$QUEUE_URL" \
  --attribute-names VisibilityTimeout RedrivePolicy --query Attributes --output json
echo "Tables   : $(aws dynamodb list-tables --query TableNames --output text)"
echo "TTL      : $(aws dynamodb describe-time-to-live --table-name idempotency --query 'TimeToLiveDescription.[AttributeName,TimeToLiveStatus]' --output text)"
echo "Stream   : $(aws kinesis describe-stream-summary --stream-name flashticket-sales --query 'StreamDescriptionSummary.[StreamName,StreamStatus,OpenShardCount]' --output text)"
echo "Bootstrap terminé."
