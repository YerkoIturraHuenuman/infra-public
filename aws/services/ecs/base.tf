# Recursos de la base (otro repo): solo se leen, nunca se crean ni se borran aqui.
variable "region" {
  type = string
}

data "aws_caller_identity" "current" {}

data "aws_ecs_cluster" "main" {
  cluster_name = "main"
}

# Logs de todas las apps.
data "aws_cloudwatch_log_group" "apps" {
  name = "/ecs/apps"
}

# Rol con el que ECS descarga imagenes, escribe logs e inyecta secretos.
data "aws_iam_role" "ecs_ejecucion" {
  name = "ecs-ejecucion"
}
