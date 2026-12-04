"""process-order : consomme un lot de messages SQS, de façon idempotente.

Variables d'environnement : TABLE_ORDERS, TABLE_IDEMPOTENCY, STREAM_NAME.
L'endpoint LocalStack est lu automatiquement dans AWS_ENDPOINT_URL quand il est défini.
"""
import json
import os
import time

import boto3
from botocore.exceptions import ClientError

dynamodb = boto3.client("dynamodb")
kinesis = boto3.client("kinesis")

TABLE_ORDERS = os.environ.get("TABLE_ORDERS", "orders")
TABLE_IDEMPOTENCY = os.environ.get("TABLE_IDEMPOTENCY", "idempotency")
STREAM_NAME = os.environ.get("STREAM_NAME", "flashticket-sales")
TTL_SECONDS = 24 * 3600
# Au-delà de ce délai, une clé IN_PROGRESS est considérée comme abandonnée (plantage) : on la reprend.
# Même valeur que la visibilité de la file : le traitement d'origine ne peut plus être en cours.
STALE_SECONDS = 60


def log(level, msg, **fields):
    # ensure_ascii=False : « traitée » reste lisible (sinon « traitée ») et --filter-pattern le retrouve.
    print(json.dumps({"level": level, "msg": msg, **fields}, ensure_ascii=False))


class StillInProgress(Exception):
    """Une autre exécution traite cette clé en ce moment : réessayer plus tard."""


def reserve(key, order_id):
    """Réserve la clé d'idempotence.

    Renvoie l'orderId à utiliser, ou None si la commande est déjà traitée (DONE).
    Lève StillInProgress si une autre exécution est en cours.
    """
    now = int(time.time())
    try:
        dynamodb.put_item(
            TableName=TABLE_IDEMPOTENCY,
            Item={
                "pk": {"S": key},
                "status": {"S": "IN_PROGRESS"},
                "orderId": {"S": order_id},
                "startedAt": {"N": str(now)},
                "ttl": {"N": str(now + TTL_SECONDS)},
            },
            ConditionExpression="attribute_not_exists(pk)",
        )
        return order_id
    except ClientError as exc:
        if exc.response["Error"]["Code"] != "ConditionalCheckFailedException":
            raise

    # La clé existe déjà : doublon. Que faire dépend de son état.
    item = dynamodb.get_item(TableName=TABLE_IDEMPOTENCY, Key={"pk": {"S": key}}, ConsistentRead=True).get("Item")
    if item is None:  # expirée entre-temps : on retente depuis le début
        return reserve(key, order_id)
    if item["status"]["S"] == "DONE":
        return None
    started_at = int(item.get("startedAt", {"N": "0"})["N"])
    if now - started_at < STALE_SECONDS:
        raise StillInProgress(key)

    # IN_PROGRESS depuis trop longtemps : l'exécution précédente a planté. On reprend la clé
    # (écriture conditionnelle : une seule reprise gagne) en gardant l'orderId d'origine.
    try:
        dynamodb.update_item(
            TableName=TABLE_IDEMPOTENCY,
            Key={"pk": {"S": key}},
            UpdateExpression="SET startedAt = :now",
            ConditionExpression="#s = :inprog AND startedAt = :old",
            ExpressionAttributeNames={"#s": "status"},
            ExpressionAttributeValues={
                ":now": {"N": str(now)},
                ":inprog": {"S": "IN_PROGRESS"},
                ":old": {"N": str(started_at)},
            },
        )
    except ClientError as exc:
        if exc.response["Error"]["Code"] == "ConditionalCheckFailedException":
            raise StillInProgress(key) from exc
        raise
    log("warn", "reprise d'une clé abandonnée", idempotencyKey=key, orderId=item["orderId"]["S"])
    return item["orderId"]["S"]


def process_message(order):
    """Traite UNE commande. Lève une exception pour la signaler en échec."""
    for field in ("orderId", "idempotencyKey", "eventId", "seats", "email"):
        if field not in order:
            raise ValueError(f"champ manquant : {field}")
    key = order["idempotencyKey"]
    correlation_id = order.get("correlationId", "")

    # 1. Réservation atomique de la clé.
    order_id = reserve(key, order["orderId"])
    if order_id is None:
        log("info", "doublon ignoré (déjà traité)", idempotencyKey=key, correlationId=correlation_id)
        return

    # 2. Enregistrement de la commande (même orderId en cas de reprise : réécriture sans effet).
    dynamodb.put_item(
        TableName=TABLE_ORDERS,
        Item={
            "orderId": {"S": order_id},
            "idempotencyKey": {"S": key},
            "correlationId": {"S": correlation_id},
            "eventId": {"S": order["eventId"]},
            "seats": {"N": str(int(order["seats"]))},
            "email": {"S": order["email"]},
            "status": {"S": "CONFIRMED"},
            "createdAt": {"S": order.get("createdAt", "")},
        },
    )

    # 3. Événement OrderConfirmed dans le stream.
    kinesis.put_record(
        StreamName=STREAM_NAME,
        PartitionKey=order["eventId"],
        Data=json.dumps({
            "type": "OrderConfirmed",
            "orderId": order_id,
            "eventId": order["eventId"],
            "seats": int(order["seats"]),
            "correlationId": correlation_id,
            "confirmedAt": int(time.time()),
        }).encode(),
    )

    # 4. Clé DONE seulement à la fin : un plantage avant ce point laisse la clé IN_PROGRESS, donc reprenable.
    dynamodb.update_item(
        TableName=TABLE_IDEMPOTENCY,
        Key={"pk": {"S": key}},
        UpdateExpression="SET #s = :done",
        ExpressionAttributeNames={"#s": "status"},
        ExpressionAttributeValues={":done": {"S": "DONE"}},
    )
    log("info", "commande traitée", orderId=order_id, correlationId=correlation_id)


def handler(event, context):
    failures = []
    for record in event.get("Records", []):
        try:
            order = json.loads(record["body"])
            process_message(order)
        except Exception as exc:  # BLE001 : on renvoie l'élément en échec, pas tout le lot
            log("error", "message en échec", messageId=record["messageId"], error=str(exc))
            failures.append({"itemIdentifier": record["messageId"]})
    # ReportBatchItemFailures : seuls ces messages seront rejoués.
    return {"batchItemFailures": failures}
