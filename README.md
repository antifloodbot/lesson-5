# Lesson 5 — Terraform: S3 backend, VPC, ECR

Terraform-конфігурація для AWS (`eu-north-1`), яка створює:

1. **S3 + DynamoDB** — віддалене зберігання стейту з версіюванням і блокуванням.
2. **VPC** — 3 публічні та 3 приватні підмережі, Internet Gateway, NAT Gateway, таблиці маршрутів.
3. **ECR** — репозиторій для Docker-образів з автоматичним скануванням.

## Структура проєкту

```
lesson-5/
├── main.tf                  # Провайдер AWS і підключення модулів
├── backend.tf               # Бекенд для стейту (S3 + DynamoDB)
├── outputs.tf               # Загальні вихідні дані з усіх модулів
├── modules/
│   ├── s3-backend/
│   │   ├── s3.tf            # S3-бакет: версіювання, шифрування, блок публічного доступу
│   │   ├── dynamodb.tf      # DynamoDB-таблиця для блокування стейту
│   │   ├── variables.tf
│   │   └── outputs.tf       # URL бакета, ім'я таблиці
│   ├── vpc/
│   │   ├── vpc.tf           # VPC, підмережі, Internet Gateway, NAT Gateway
│   │   ├── routes.tf        # Таблиці маршрутів та асоціації
│   │   ├── variables.tf
│   │   └── outputs.tf
│   └── ecr/
│       ├── ecr.tf           # ECR-репозиторій, політика доступу, lifecycle
│       ├── variables.tf
│       └── outputs.tf       # URL репозиторію
└── README.md
```

## Вимоги

- Terraform >= 1.5
- AWS CLI з налаштованими обліковими даними (`aws configure` / `aws sso login`)
- Права на створення S3, DynamoDB, VPC/EC2, ECR, IAM-політик репозиторію

## Перший запуск (bootstrap бекенду)

Бекенд `s3` вимагає, щоб бакет і таблиця **вже існували** на момент `terraform init`.
Оскільки їх створює цей же проєкт, перший запуск відбувається у два етапи:

```bash
# 1. Тимчасово вимкнути бекенд — стейт буде локальним
mv backend.tf backend.tf.disabled

terraform init
terraform apply          # створює S3, DynamoDB, VPC, ECR

# 2. Повернути бекенд і перенести локальний стейт в S3
mv backend.tf.disabled backend.tf
terraform init -migrate-state   # відповісти "yes"
```

Після цього стейт зберігається в `s3://antifloodbot-terraform-state-lesson-5/lesson-5/terraform.tfstate`,
а блокування — у таблиці `terraform-locks`.

> Ім'я S3-бакета глобально унікальне. Якщо воно зайняте, змініть `bucket_name` у `main.tf`
> і `bucket` у `backend.tf` (значення мають збігатися).

## Основні команди

```bash
terraform init      # ініціалізація: завантаження провайдерів, модулів, підключення бекенду
terraform plan      # перегляд змін, які будуть застосовані
terraform apply     # створення/оновлення ресурсів
terraform destroy   # видалення всіх ресурсів
terraform output    # перегляд вихідних даних
```

## Видалення інфраструктури

`terraform destroy` видаляє також S3-бакет і DynamoDB-таблицю, у яких лежить сам стейт.
Щоб не втратити стейт посеред видалення, спочатку переносимо його локально:

```bash
mv backend.tf backend.tf.disabled
terraform init -migrate-state   # стейт копіюється з S3 у локальний terraform.tfstate
terraform destroy
mv backend.tf.disabled backend.tf
```

Для повторного розгортання — знову виконати кроки з розділу «Перший запуск».

> ⚠️ NAT Gateway та Elastic IP тарифікуються погодинно. Видаляйте ресурси після перевірки.

## Модулі

### `s3-backend`

Сховище для стейт-файлів Terraform.

| Ресурс | Призначення |
|---|---|
| `aws_s3_bucket` | Бакет для стейтів (`force_destroy = true` для навчальних цілей) |
| `aws_s3_bucket_versioning` | Версіювання — історія всіх версій стейту |
| `aws_s3_bucket_server_side_encryption_configuration` | Шифрування AES256 |
| `aws_s3_bucket_public_access_block` | Повна заборона публічного доступу |
| `aws_s3_bucket_ownership_controls` | Вимкнені ACL (`BucketOwnerEnforced`) |
| `aws_dynamodb_table` | Таблиця `terraform-locks` з ключем `LockID` (on-demand) для блокування стейту |

Змінні: `bucket_name`, `table_name`, `force_destroy`.
Виходи: `s3_bucket_name`, `s3_bucket_url`, `s3_bucket_arn`, `dynamodb_table_name`, `dynamodb_table_arn`.

### `vpc`

Мережева інфраструктура.

- VPC `10.0.0.0/16` з увімкненими DNS hostnames.
- 3 публічні підмережі (`10.0.1-3.0/24`) у `eu-north-1a/b/c`, автопризначення публічних IP.
- 3 приватні підмережі (`10.0.4-6.0/24`) у тих самих AZ.
- Internet Gateway — вихід в інтернет для публічних підмереж.
- NAT Gateway з Elastic IP у першій публічній підмережі — вихідний доступ в інтернет для приватних підмереж
  (один NAT для економії; для продакшену варто ставити по NAT у кожну AZ).
- Публічна таблиця маршрутів: `0.0.0.0/0 → IGW`; приватна: `0.0.0.0/0 → NAT`.

Змінні: `vpc_cidr_block`, `public_subnets`, `private_subnets`, `availability_zones`, `vpc_name`.
Виходи: `vpc_id`, `public_subnet_ids`, `private_subnet_ids`, `internet_gateway_id`, `nat_gateway_id`, ID таблиць маршрутів.

### `ecr`

Реєстр Docker-образів.

- Репозиторій `lesson-5-ecr` зі `scan_on_push = true` — кожен образ сканується на вразливості при push.
- Шифрування AES256, `force_delete = true` для навчального `destroy`.
- Політика доступу: push/pull дозволено лише principal'ам поточного AWS-акаунта.
- Lifecycle-політика: зберігаються лише 10 останніх образів.

Змінні: `ecr_name`, `scan_on_push`, `image_tag_mutability`, `force_delete`.
Виходи: `repository_url`, `repository_arn`, `repository_name`.

Приклад push образу:

```bash
REPO=$(terraform output -raw ecr_repository_url)
aws ecr get-login-password --region eu-north-1 | docker login --username AWS --password-stdin "${REPO%%/*}"
docker tag my-app:latest "$REPO:latest"
docker push "$REPO:latest"
```
