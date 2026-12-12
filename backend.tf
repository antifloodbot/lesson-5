# Бекенд для зберігання стейту в S3 з блокуванням через DynamoDB.
# ВАЖЛИВО: бакет і таблиця мають існувати ДО `terraform init` з цим бекендом.
# Перший запуск див. у README.md (розділ «Перший запуск»).
terraform {
  backend "s3" {
    bucket         = "antifloodbot-terraform-state-lesson-5"
    key            = "lesson-5/terraform.tfstate"
    region         = "eu-north-1"
    dynamodb_table = "terraform-locks"
    encrypt        = true
  }
}
