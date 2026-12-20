import json
import os
import urllib.parse
import urllib.request

import boto3


def handler(event, _context):
    parameter_name = os.environ["TELEGRAM_TOKEN_PARAMETER"]
    chat_id = os.environ["TELEGRAM_CHAT_ID"]
    token = boto3.client("ssm").get_parameter(
        Name=parameter_name,
        WithDecryption=True,
    )["Parameter"]["Value"]

    for record in event["Records"]:
        alarm = json.loads(record["Sns"]["Message"])
        state = alarm.get("NewStateValue", "UNKNOWN")
        name = alarm.get("AlarmName", "CloudWatch alarm")
        icon = "🚨" if state == "ALARM" else "✅"
        message = f"{icon} {name}: {state}"
        payload = urllib.parse.urlencode(
            {"chat_id": chat_id, "text": message}
        ).encode()
        request = urllib.request.Request(
            f"https://api.telegram.org/bot{token}/sendMessage",
            data=payload,
            method="POST",
        )
        with urllib.request.urlopen(request, timeout=10) as response:
            if response.status >= 300:
                raise RuntimeError(
                    f"Telegram returned HTTP {response.status}"
                )
