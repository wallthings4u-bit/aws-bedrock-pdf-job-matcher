# aws-bedrock-pdf-job-matcher

複数チャネル（Email / LINE）から届くIT案件情報を自動収集・統一フォーマットのPDFへ変換し、**Amazon Bedrock（Amazon Nova Lite）** を用いて職務経歴書PDFとマルチモーダル比較・適合度スコアリング・返信ドラフト生成までを完全サーバーレスで自動化するシステムです。

---

## 1. 背景と解決する課題

フリーランスや派遣エンジニアが複数のエージェントから案件紹介を受ける際、以下の課題が発生します。

* **情報の分散**: メール（長文テキスト）やLINEなど、チャネルごとにフォーマットがバラバラで比較・管理しづらい。
* **確認・返信コスト**: すべての案件に目を通し、自身のスキルシートと照らし合わせてエントリー文面を作成する作業に時間がかかる。
* **ノイズによるAI課金**: メルマガや対象外の営業メールまでAIに投げると無駄な推論コストが発生する。

本システムでは、**「特定エージェントのメールおよびLINEメッセージのみを自動抽出 → 統一レイアウトPDF化 → AIによる職務経歴書との直接突合・返信ドラフト作成 → 通知」** のパイプラインをフルマネージド＆サーバーレスで構築し、案件選定から応募までのリードタイムを大幅に短縮します。

---

## 2. システムアーキテクチャ

Amazon SES（メール受信）と Amazon Bedrock（Nova Lite）を単一リージョンで完結させるため、**`us-west-2`（オレゴン）** に全リソースをデプロイしています。

```mermaid
flowchart LR
    subgraph Input["1. 入力チャネル"]
        Gmail["普段のGmail<br/>(自動転送フィルタ)"] -->|指定ドメインのみ転送| SES["Amazon SES<br/>(受信ルール)"]
        LINE["LINE公式アカウント<br/>(Messaging API)"] -->|HTTPS POST| FURL["Lambda Function URL<br/>(署名検証)"]
    end

    subgraph Ingest["2. 正規化・PDF変換"]
        SES -->|生メール保存| S3Raw[("Amazon S3<br/>(Raw Bucket)")]
        S3Raw -->|S3 Event| L1["Lambda 1: Ingest<br/>(Python 3.12 / ReportLab)"]
        FURL --> L1
        L1 -->|日本語統一PDF生成| S3Jobs[("Amazon S3<br/>(Archive: jobs/)")]
    end

    subgraph Eval["3. AIマルチモーダル評価 & 通知"]
        S3Jobs -->|S3 Event| L2["Lambda 2: Evaluator<br/>(Python 3.12)"]
        S3Know[("Amazon S3<br/>(Archive: knowledge/)<br/>職務経歴書PDF")] -.->|PDF直接読込| L2
        L2 <-->|Converse API<br/>Document比較| Bedrock["Amazon Bedrock<br/>(amazon.nova-lite-v1:0)"]
        L2 -->|構造化データ保存| DDB[("Amazon DynamoDB")]
        L2 -->|スコア・ドラフト通知| SNS["Amazon SNS<br/>(Email通知)"]
    end
```

---

## 3. 技術スタック

| カテゴリ | 採用技術・サービス | 用途・選定理由 |
| :--- | :--- | :--- |
| **AI / LLM** | Amazon Bedrock (`amazon.nova-lite-v1:0`) | Converse APIのDocument機能により、テキスト抽出処理を介さずPDFバイナリを直接比較・評価 |
| **Compute** | AWS Lambda (Python 3.12) / Function URL | イベント駆動処理。API Gatewayを省きFunction URLを直接利用することで待機コスト・構成を削減 |
| **Storage / DB** | Amazon S3 / Amazon DynamoDB | メール原本・統一PDF・職務経歴書の保管、および構造化された評価スコア・ドラフトの永続化 |
| **Messaging** | Amazon SES / Amazon SNS / LINE Messaging API | 独自ドメインでのメール受信、および評価結果の即時メール通知 |
| **IaC / CI/CD** | Terraform / GitHub Actions / tfsec | 全30リソースのコード管理、OIDCによるキーレス認証、静的セキュリティ解析の自動化 |
| **PDF生成** | ReportLab / IPAGothic | メール・LINEのテキストを日本語フォント付きの統一A4レイアウトPDFへ変換 |

---

## 4. 設計上の工夫・こだわりポイント

### ① Gmail自動転送を見据えたドメインホワイトリスト抽出
普段使っているGmailからSESへ自動転送すると、メールヘッダの `From` が自分のGmailアドレスに書き換わります。また、エージェントのメールアドレス（例：`@persol.co.jp`）が案件詳細の末尾（署名欄）に記載されるケースも多くあります。
* メールヘッダの `From` と **メール本文全体** を対象に正規表現でドメインを抽出し、環境変数 `ALLOWED_EMAIL_DOMAINS` と照合するホワイトリスト方式を実装。
* 対象外ドメインのメールはPDF化およびBedrock呼び出しの前に早期リターンさせることで、不要な推論コストをゼロに抑えています。

### ② API GatewayレスなLINE Webhook構成とセキュリティ担保
* LINE Messaging APIのWebhookエンドポイントに **Lambda Function URL** を採用し、API Gatewayのコストと設定複雑性を排除しました。
* `authorization_type = "NONE"` で公開しつつ、Lambdaコード内で `X-Line-Signature` ヘッダを用いた **HMAC-SHA256署名検証** を必須化することで、正規のLINEプラットフォーム以外からの不正リクエストを遮断しています。

### ③ Bedrock Converse APIによるPDFバイナリの直接比較
* 従来のRAG構成で必要となるPDFテキスト抽出ライブラリ（`pypdf` 等）やチャンキング処理を省き、**職務経歴書PDF（`knowledge/`）** と **新着案件PDF（`jobs/`）** をそのままBedrock Converse APIの `document` ブロックとして渡しています。
* レイアウトや表組みの文脈を保ったまま、保有資格・経験年数・希望条件との適合度（0〜100点）および担当者名を反映した返信ドラフトをJSON形式で構造化出力します。

### ④ 最小権限の原則とセキュアなCI/CDパイプライン（OIDC + tfsec）
* 取り込み用Lambda（`iam_ingest.tf`）とAI評価用Lambda（`iam_evaluator.tf`）でIAMロールを厳密に分離し、それぞれ必要最小限の権限のみを付与。
* GitHub ActionsからAWSへの認証にはIAMアクセスキーを使用せず、**OIDC（OpenID Connect）** による一時クレデンシャルを採用。
* `terraform plan/apply` の前に **tfsec** による静的セキュリティスキャンを実行し、暗号化や権限設定の不備を自動検知。
* Lambda 1（Ingest）に含まれるC拡張ライブラリ（ReportLab / Pillow）は、GitHub Actions上で `--platform manylinux2014_x86_64 --python-version 3.12` を指定してビルドし、実行環境とのバイナリ不整合を防止しています。

---

## 5. 通知出力サンプル

案件受信から約10〜20秒後に、以下のような評価レポートと返信ドラフトがメールで届きます。

```text
新しい案件のAI自動判定が完了しました。

========================================
■ 判定結果: ★本命候補（適合度スコア: 85 / 100点）
■ 案件名  : AWS SaaSアプリケーションの開発・運用支援
■ 単価    : 記載なし
■ 勤務形態: フルリモート
■ 保存PDF : s3://aws-bedrock-pdf-job-matcher-archive-xxxxxxxx/jobs/20261205_021619_email_816534da.pdf
========================================

【1. 案件要約】
AWS SaaSアプリケーションの開発・運用支援案件。開発言語はPython、SQL。
AWS認定資格の保有者およびサーバーレスアーキテクチャの構築・運用経験が求められる。

【2. 職務経歴書との照合・評価理由】
候補者の職務経歴書に記載されているAWS認定資格と、PythonおよびSQLの実務経験が案件の要件と一致しています。

【3. そのまま使える返信ドラフト】
----------------------------------------
拝啓、〇〇様
この度はAWS SaaSアプリケーションの開発・運用支援案件のご紹介をいただき、誠にありがとうございます。
...
----------------------------------------
```

---

## 6. ディレクトリ構成

```text
.
├── .github/
│   └── workflows/
│       └── deploy.yml          # tfsec検証・Python依存ビルド・Terraform自動デプロイ
├── src/
│   ├── ingest/
│   │   ├── handler.py          # Email(S3) / LINE(Function URL) 振り分け・ドメインフィルタ
│   │   ├── parsers.py          # EMLパース・ドメイン抽出・LINE署名検証
│   │   ├── pdf_generator.py    # ReportLab + IPAGothic による統一PDF生成
│   │   └── requirements.txt    # reportlab==4.2.5
│   └── evaluator/
│       ├── handler.py          # Archive S3イベント受信・評価フロー制御
│       ├── bedrock_client.py   # Bedrock Converse API 呼び出し・PDF突合・JSON構造化
│       ├── prompts.py          # システムプロンプト・評価基準定義
│       └── storage_notifier.py # DynamoDB保存・SNS通知フォーマット生成
└── terraform/
    ├── dynamodb.tf             # 評価結果・返信ドラフト保存用テーブル
    ├── iam_evaluator.tf        # Lambda 2 (Evaluator) 用 最小権限IAMロール
    ├── iam_ingest.tf           # Lambda 1 (Ingest) 用 最小権限IAMロール
    ├── lambda_evaluator.tf     # Lambda 2 本体・Archive S3トリガー設定
    ├── lambda_ingest.tf        # Lambda 1 本体・Function URL・Raw S3トリガー設定
    ├── providers.tf            # AWSプロバイダ・S3バックエンド設定
    ├── s3.tf                   # Rawバケット・Archiveバケット・暗号化設定
    ├── ses_sns.tf              # SES受信ルール・SNSトピック・サブスクリプション設定
    └── variables.tf            # リージョン・ドメインホワイトリスト・シークレット変数定義
```

---

## 7. セットアップ・運用手順

1. **GitHub Secrets の登録**
   * `AWS_ROLE_ARN`: OIDC認証用のIAMロールARN
   * `TF_STATE_BUCKET`: Terraform State保存用S3バケット名
   * `SES_RECEIVE_DOMAIN`: SESメール受信用サブドメイン
   * `NOTIFICATION_EMAIL`: 評価結果を受け取る通知先メールアドレス
   * `LINE_CHANNEL_SECRET` / `LINE_CHANNEL_ACCESS_TOKEN`: LINE Developersのチャネル情報
2. **デプロイ**
   * `main` ブランチへのプッシュで GitHub Actions が起動し、全AWSリソースが自動構築されます。
3. **ナレッジPDFの配置**
   * 作成された Archive S3バケットの `knowledge/` プレフィックス配下に、自身の職務経歴書PDFをアップロードします。
4. **Gmail自動転送・LINE Webhookの設定**
   * Gmailのフィルタ機能で対象エージェントからのメールを `<任意>@<SES_RECEIVE_DOMAIN>` へ自動転送設定します。
   * LINE Developersコンソールで `lambda_ingest` の Function URL を Webhook URL に登録します。
