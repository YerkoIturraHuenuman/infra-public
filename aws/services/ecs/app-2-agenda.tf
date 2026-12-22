# app-2-agenda: agenda ambulatoria (problema No-show), cuatro servicios en la VM
# vm1-shared, cada uno en su propio servicio de ECS:
#   scheduling-front       (Next)    3002  publico, por Caddy
#   scheduling-bff         (Nest)    4002  publico solo bajo /api, por Caddy
#   scheduling-service     (Nest)    4102  privado, con su base de datos
#   notifications-service  (Nest)    4202  privado, con su base de datos
#
# Red "bridge". Solo front y bff publican puerto en la VM (para Caddy).
# Nucleo, notificaciones y bases no publican nada: se hablan por la red privada
# "agenda", a la que la base une a cada contenedor con la etiqueta red=agenda,
# con estos nombres: core, notifications, bff, db-core y db-notifications.
# Las imagenes deben ser arm64 (la VM es ARM).
#
# Las bases no tienen contrasena: no publican puerto y solo se alcanzan desde
# la red "agenda". No hay parametros que crear a mano.
#
# La VM, el cluster, el log group y Caddy (rutas publicas) son de la base, que
# se administra en otro repo: aqui solo se leen.
#
# Si un despliegue falla varias veces (3), ECS lo marca como fallido y deja de
# intentar: hay que revisar y volver a desplegar.

# Sin uso desde que se quito Service Connect: borrar en un cambio posterior,
# cuando ya ningun servicio lo tenga registrado.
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
  # Un prefijo de logs por servicio.
  app_2_agenda_logs = {
    for s in ["front", "bff", "service", "notifications"] : s => {
      logDriver = "awslogs"
      options = {
        awslogs-group         = data.aws_cloudwatch_log_group.apps.name
        awslogs-region        = var.region
        awslogs-stream-prefix = "app-2-agenda-${s}"
      }
    }
  }
  # Espera a la base (la red privada se conecta despues de arrancar), migra y
  # arranca. DB_HOST llega en ENTORNO, por eso la espera se hace en node.
  app_2_agenda_esperar_bd = <<-JS
    const net = require("net");
    const url = process.env.DATABASE_URL ? new URL(process.env.DATABASE_URL) : null;
    const host = url ? url.hostname : process.env.DB_HOST;
    const port = Number((url ? url.port : process.env.DB_PORT) || 5432);
    const fin = Date.now() + 90000;
    (function probar() {
      const s = net.connect(port, host);
      s.setTimeout(2000, () => s.destroy(new Error("sin respuesta")));
      s.on("connect", () => process.exit(0));
      s.on("error", () => {
        if (Date.now() > fin) { console.error("La base no responde: " + host + ":" + port); process.exit(1); }
        setTimeout(probar, 1000);
      });
    })();
  JS
  app_2_agenda_arrancar_con_bd = [
    "sh", "-c",
    "node -e \"$ESPERAR_BD\" && node_modules/.bin/prisma migrate deploy && exec node dist/src/main.js",
  ]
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
      logConfiguration = local.app_2_agenda_logs["front"]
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
      dockerLabels     = { red = "agenda", alias = "bff" }
      portMappings     = [{ containerPort = 4002, hostPort = 4002 }]
      logConfiguration = local.app_2_agenda_logs["bff"]
    },
  ])
}

resource "aws_ecs_service" "app-2-agenda-bff" {
  name            = "app-2-agenda-bff"
  cluster         = data.aws_ecs_cluster.main.arn
  task_definition = aws_ecs_task_definition.app-2-agenda-bff.arn
  desired_count   = 1

  # Apagado explicito: quitar el bloque no lo desactiva en AWS.
  service_connect_configuration {
    enabled = false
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
      dockerLabels      = { red = "agenda", alias = "core" }
      command           = local.app_2_agenda_arrancar_con_bd
      # Secretos y variables de GitHub del repo scheduling-service.
      environment = concat(local.app_2_agenda_cargar_entorno, [{ name = "ESPERAR_BD", value = local.app_2_agenda_esperar_bd }])
      secrets = [
        { name = "ENTORNO", valueFrom = "${local.app_2_agenda_ssm}/scheduling-service/ENTORNO" },
      ]
      logConfiguration = local.app_2_agenda_logs["service"]
    },
    {
      name              = "db"
      image             = "postgres:16"
      memoryReservation = 128
      dockerLabels      = { red = "agenda", alias = "db-core" }
      # Sin contrasena: la base no publica puerto y solo se ve en la red "agenda".
      environment = [
        { name = "POSTGRES_HOST_AUTH_METHOD", value = "trust" },
      ]
      mountPoints      = [{ sourceVolume = "datos", containerPath = "/var/lib/postgresql/data" }]
      logConfiguration = local.app_2_agenda_logs["service"]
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

  # Apagado explicito: quitar el bloque no lo desactiva en AWS.
  service_connect_configuration {
    enabled = false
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
      dockerLabels      = { red = "agenda", alias = "notifications" }
      command           = local.app_2_agenda_arrancar_con_bd
      # Secretos y variables de GitHub del repo notifications-service.
      environment = concat(local.app_2_agenda_cargar_entorno, [{ name = "ESPERAR_BD", value = local.app_2_agenda_esperar_bd }])
      secrets = [
        { name = "ENTORNO", valueFrom = "${local.app_2_agenda_ssm}/notifications-service/ENTORNO" },
      ]
      logConfiguration = local.app_2_agenda_logs["notifications"]
    },
    {
      name              = "db"
      image             = "postgres:16"
      memoryReservation = 128
      dockerLabels      = { red = "agenda", alias = "db-notifications" }
      # Sin contrasena: la base no publica puerto y solo se ve en la red "agenda".
      environment = [
        { name = "POSTGRES_HOST_AUTH_METHOD", value = "trust" },
      ]
      mountPoints      = [{ sourceVolume = "datos", containerPath = "/var/lib/postgresql/data" }]
      logConfiguration = local.app_2_agenda_logs["notifications"]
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

  # Apagado explicito: quitar el bloque no lo desactiva en AWS.
  service_connect_configuration {
    enabled = false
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
