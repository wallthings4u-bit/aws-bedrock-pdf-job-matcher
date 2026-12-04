# ==============================================================================
# DynamoDB テーブル定義（AI判定結果・案件メタデータ保管用）
# ==============================================================================
#tfsec:ignore:aws-dynamodb-table-customer-key
resource "aws_dynamodb_table" "jobs" {
  # AWS上で作成されるテーブル名（例: aws-bedrock-pdf-job-matcher-jobs）
  name = "${var.project_name}-jobs"

  # 【重要：コスト最適化】課金モードの指定
  # "PAY_PER_REQUEST"（オンデマンドモード）を指定すると、事前のキャパシティ予約が不要になり、
  # 読み書きした回数分だけの完全従量課金になります（今回の規模なら月額ほぼ0円〜数円）。
  billing_mode = "PAY_PER_REQUEST"

  # パーティションキー（主キー）の列名指定
  # RDBでいう「PRIMARY KEY」にあたり、1件ごとの案件を一意に識別するID（S3のファイル名など）を入れます。
  hash_key = "job_id"

  # キーとして使用する項目のデータ型定義
  # ※DynamoDBはスキーマレスなので、キー以外の項目（単価・判定結果・返信文など）は事前に定義不要です。
  attribute {
    name = "job_id"
    type = "S" # "S" = String（文字列型）, "N" = Number（数値型）, "B" = Binary（バイナリ型）
  }

  # 【セキュリティ】保存データの暗号化（AWS管理キーによる自動暗号化）
  # tfsecなどのセキュリティチェックツールをパスするため明示的に有効化しています。
  server_side_encryption {
    enabled = true
  }

  # 【データ保護】ポイントインタイムリカバリ（PITR）
  # 誤ってデータを消したり上書きしたりしても、過去35日間の任意の時点に復元できるバックアップ機能です。
  point_in_time_recovery {
    enabled = true
  }
}
