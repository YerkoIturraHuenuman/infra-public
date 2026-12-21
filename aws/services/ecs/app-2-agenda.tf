# app-2-agenda: agenda ambulatoria (problema No-show), cuatro servicios en la VM
# vm1-shared, cada uno en su propio servicio de ECS:
#   scheduling-front       (Next)    3002  publico, por Caddy
#   scheduling-bff         (Nest)    4002  publico solo bajo /api, por Caddy
#   scheduling-service     (Nest)    4102  privado, con su base de datos
#   notifications-service  (Nest)    4202  privado, con su base de datos
#
# Red "bridge". Puertos unicos entre apps: front 300N, bff 400N, nucleo 41NN,
# notificaciones 42NN. Front y bff publican su puerto en la VM para Caddy.
# Nucleo y notificaciones no publican puerto: el bff les habla por Service
# Connect (namespace privado "agenda"), con los nombres scheduling-service y
# notifications-service. El firewall solo abre 80/443.
# Las imagenes deben ser arm64 (la VM es ARM).
#
# Las bases no tienen contrasena: no publican puerto y solo las usa el
# contenedor de su misma tarea. No hay parametros que crear a mano.
#
# La VM, el cluster, el log group y Caddy (rutas publicas) son de la base, que
# se administra en otro repo: aqui solo se leen.
#
# Si un despliegue falla varias veces (3), ECS lo marca como fallido y deja de
# intentar: hay que revisar y volver a desplegar.

resource "aws_service_discovery_http_namespace" "app_2_agenda" {
  name        = "agenda"
  description = "Red privada entre los servicios de app-2-agenda"
}

data "aws_iam_policy" "limite_de_permisos_agenda" {
  name = "limite-de-permisos"
}

data "aws_iam_policy_document" "app_2_agenda_tarea_trust" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}

# Rol de las tareas del nucleo y las notificaciones: solo permite ECS Exec,
# que usa el workflow "Reiniciar datos de la BD" para entrar al contenedor.
resource "aws_iam_role" "app_2_agenda_tarea" {
  name                 = "app-2-agenda-tarea"
  assume_role_policy   = data.aws_iam_policy_document.app_2_agenda_tarea_trust.json
  permissions_boundary = data.aws_iam_policy.limite_de_permisos_agenda.arn
}

data "aws_iam_policy_document" "app_2_agenda_tarea_exec" {
  statement {
    actions = [
      "ssmmessages:CreateControlChannel",
      "ssmmessages:CreateDataChannel",
      "ssmmessages:OpenControlChannel",
      "ssmmessages:OpenDataChannel",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "app_2_agenda_tarea_exec" {
  name   = "ecs-exec"
  role   = aws_iam_role.app_2_agenda_tarea.id
  policy = data.aws_iam_policy_document.app_2_agenda_tarea_exec.json
}

locals {
  app_2_agenda_logs = {
    logDriver = "awslogs"
    options = {
      awslogs-group         = data.aws_cloudwatch_log_group.apps.name
      awslogs-region        = var.region
      awslogs-stream-prefix = "app-2-agenda"
    }
  }
  app_2_agenda_ssm = "arn:aws:ssm:${var.region}:${data.aws_caller_identity.current.account_id}:parameter/apps/app-2-agenda"
  app_2_agenda_cargar_entorno = [
    { name = "NODE_OPTIONS", value = "--import=data:text/javascript,Object.assign(process.env,JSON.parse(process.env.ENTORNO||'{}'))" },
  ]
}

# --- front ---

resource "aws_ecs_task_definition" "app-2-agenda-front" {
  family                   = "app-2-agenda-front"
  requires_compatibilities = ["EC2"]
  network_mode             = "bridge"
  execution_role_arn       = data.aws_iam_role.ecs_ejecucion.arn

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "ARM64"
  }

  container_definitions = jsonencode([
    {
      name              = "front"
      image             = "ghcr.io/yerkoiturrahuenuman/scheduling-front:latest" # repo scheduling-front
      memoryReservation = 128
      # Secretos y variables de GitHub del repo scheduling-front.
      environment = local.app_2_agenda_cargar_entorno
      secrets = [
        { name = "ENTORNO", valueFrom = "${local.app_2_agenda_ssm}/scheduling-front/ENTORNO" },
      ]
      portMappings     = [{ containerPort = 3002, hostPort = 3002 }]
      logConfiguration = local.app_2_agenda_logs
    },
  ])
}

resource "aws_ecs_service" "app-2-agenda-front" {
  name            = "app-2-agenda-front"
  cluster         = data.aws_ecs_cluster.main.arn
  task_definition = aws_ecs_task_definition.app-2-agenda-front.arn
  desired_count   = 1

  deployment_minimum_healthy_percent = 0
  deployment_maximum_percent         = 100

  deployment_circuit_breaker {
    enable   = true
    rollback = false
  }

  placement_constraints {
    type       = "memberOf"
    expression = "attribute:maquina == vm1-shared"
  }
}

# --- bff ---

resource "aws_ecs_task_definition" "app-2-agenda-bff" {
  family                   = "app-2-agenda-bff"
  requires_compatibilities = ["EC2"]
  network_mode             = "bridge"
  execution_role_arn       = data.aws_iam_role.ecs_ejecucion.arn

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "ARM64"
  }

  container_definitions = jsonencode([
    {
      name              = "bff"
      image             = "ghcr.io/yerkoiturrahuenuman/scheduling-bff:latest" # repo scheduling-bff
      memoryReservation = 192
      # Secretos y variables de GitHub del repo scheduling-bff.
      environment = local.app_2_agenda_cargar_entorno
      secrets = [
        { name = "ENTORNO", valueFrom = "${local.app_2_agenda_ssm}/scheduling-bff/ENTORNO" },
      ]
      portMappings     = [{ containerPort = 4002, hostPort = 4002 }]
      logConfiguration = local.app_2_agenda_logs
    },
  ])
}

resource "aws_ecs_service" "app-2-agenda-bff" {
  name            = "app-2-agenda-bff"
  cluster         = data.aws_ecs_cluster.main.arn
  task_definition = aws_ecs_task_definition.app-2-agenda-bff.arn
  desired_count   = 1

  service_connect_configuration {
    enabled   = true
    namespace = aws_service_discovery_http_namespace.app_2_agenda.arn
  }

  deployment_minimum_healthy_percent = 0
  deployment_maximum_percent         = 100

  deployment_circuit_breaker {
    enable   = true
    rollback = false
  }

  placement_constraints {
    type       = "memberOf"
    expression = "attribute:maquina == vm1-shared"
  }
}

# --- service ---

resource "aws_ecs_task_definition" "app-2-agenda-service" {
  family                   = "app-2-agenda-service"
  requires_compatibilities = ["EC2"]
  network_mode             = "bridge"
  execution_role_arn       = data.aws_iam_role.ecs_ejecucion.arn
  task_role_arn            = aws_iam_role.app_2_agenda_tarea.arn

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "ARM64"
  }

  container_definitions = jsonencode([
    {
      name              = "service"
      image             = "ghcr.io/yerkoiturrahuenuman/scheduling-service:latest" # repo scheduling-service
      memoryReservation = 256
      links             = ["db"]
      # Secretos y variables de GitHub del repo scheduling-service.
      environment = local.app_2_agenda_cargar_entorno
      secrets = [
        { name = "ENTORNO", valueFrom = "${local.app_2_agenda_ssm}/scheduling-service/ENTORNO" },
      ]
      portMappings     = [{ name = "http", containerPort = 4102, appProtocol = "http" }]
      logConfiguration = local.app_2_agenda_logs
    },
    {
      name              = "db"
      image             = "postgres:16"
      memoryReservation = 256
      # Sin contrasena: la base no publica puerto y solo la usa su servicio.
      environment = [
        { name = "POSTGRES_HOST_AUTH_METHOD", value = "trust" },
      ]
      mountPoints      = [{ sourceVolume = "datos", containerPath = "/var/lib/postgresql/data" }]
      logConfiguration = local.app_2_agenda_logs
    },
  ])

  # Disco persistente de la base: una carpeta de la VM.
  volume {
    name      = "datos"
    host_path = "/var/lib/apps/app-2-agenda/db-scheduling"
  }
}

resource "aws_ecs_service" "app-2-agenda-service" {
  name            = "app-2-agenda-service"
  cluster         = data.aws_ecs_cluster.main.arn
  task_definition = aws_ecs_task_definition.app-2-agenda-service.arn
  desired_count   = 1

  enable_execute_command = true

  service_connect_configuration {
    enabled   = true
    namespace = aws_service_discovery_http_namespace.app_2_agenda.arn

    service {
      port_name = "http"

      client_alias {
        port     = 4102
        dns_name = "scheduling-service"
      }
    }
  }

  deployment_minimum_healthy_percent = 0
  deployment_maximum_percent         = 100

  deployment_circuit_breaker {
    enable   = true
    rollback = false
  }

  placement_constraints {
    type       = "memberOf"
    expression = "attribute:maquina == vm1-shared"
  }
}

# --- notifications ---

resource "aws_ecs_task_definition" "app-2-agenda-notifications" {
  family                   = "app-2-agenda-notifications"
  requires_compatibilities = ["EC2"]
  network_mode             = "bridge"
  execution_role_arn       = data.aws_iam_role.ecs_ejecucion.arn
  task_role_arn            = aws_iam_role.app_2_agenda_tarea.arn

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "ARM64"
  }

  container_definitions = jsonencode([
    {
      name              = "notifications"
      image             = "ghcr.io/yerkoiturrahuenuman/notifications-service:latest" # repo notifications-service
      memoryReservation = 192
      links             = ["db"]
      # Secretos y variables de GitHub del repo notifications-service.
      environment = local.app_2_agenda_cargar_entorno
      secrets = [
        { name = "ENTORNO", valueFrom = "${local.app_2_agenda_ssm}/notifications-service/ENTORNO" },
      ]
      portMappings     = [{ name = "http", containerPort = 4202, appProtocol = "http" }]
      logConfiguration = local.app_2_agenda_logs
    },
    {
      name              = "db"
      image             = "postgres:16"
      memoryReservation = 256
      # Sin contrasena: la base no publica puerto y solo la usa su servicio.
      environment = [
        { name = "POSTGRES_HOST_AUTH_METHOD", value = "trust" },
      ]
      mountPoints      = [{ sourceVolume = "datos", containerPath = "/var/lib/postgresql/data" }]
      logConfiguration = local.app_2_agenda_logs
    },
  ])

  # Disco persistente de la base: una carpeta de la VM.
  volume {
    name      = "datos"
    host_path = "/var/lib/apps/app-2-agenda/db-notifications"
  }
}

resource "aws_ecs_service" "app-2-agenda-notifications" {
  name            = "app-2-agenda-notifications"
  cluster         = data.aws_ecs_cluster.main.arn
  task_definition = aws_ecs_task_definition.app-2-agenda-notifications.arn
  desired_count   = 1

  enable_execute_command = true

  service_connect_configuration {
    enabled   = true
    namespace = aws_service_discovery_http_namespace.app_2_agenda.arn

    service {
      port_name      = "http"
      discovery_name = "notifications-service" # unico en el namespace

      client_alias {
        port     = 4202
        dns_name = "notifications-service"
      }
    }
  }

  deployment_minimum_healthy_percent = 0
  deployment_maximum_percent         = 100

  deployment_circuit_breaker {
    enable   = true
    rollback = false
  }

  placement_constraints {
    type       = "memberOf"
    expression = "attribute:maquina == vm1-shared"
  }
}

# Que repo despliega cada servicio. Lo lee el workflow app-deploy.
resource "aws_ssm_parameter" "app-2-agenda-repos" {
  for_each = {
    "scheduling-front"      = aws_ecs_service.app-2-agenda-front.name
    "scheduling-bff"        = aws_ecs_service.app-2-agenda-bff.name
    "scheduling-service"    = aws_ecs_service.app-2-agenda-service.name
    "notifications-service" = aws_ecs_service.app-2-agenda-notifications.name
  }
  name  = "/infra/repos/${each.key}"
  type  = "String"
  value = jsonencode({ app = "app-2-agenda", servicio = each.value })
}
