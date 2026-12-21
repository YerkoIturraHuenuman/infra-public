# Adopta en este estado lo que ya existe en AWS. Se puede borrar tras el primer apply.

import {
  to = module.ecs.aws_service_discovery_http_namespace.app_2_agenda
  id = "ns-cc23zddjqs5sr44u"
}

import {
  to = module.ecs.aws_iam_role.app_2_agenda_tarea
  id = "app-2-agenda-tarea"
}

import {
  to = module.ecs.aws_iam_role_policy.app_2_agenda_tarea_exec
  id = "app-2-agenda-tarea:ecs-exec"
}

import {
  to = module.ecs.aws_ecs_service.app-2-agenda-front
  id = "main/app-2-agenda-front"
}

import {
  to = module.ecs.aws_ecs_service.app-2-agenda-bff
  id = "main/app-2-agenda-bff"
}

import {
  to = module.ecs.aws_ecs_service.app-2-agenda-service
  id = "main/app-2-agenda-service"
}

import {
  to = module.ecs.aws_ecs_service.app-2-agenda-notifications
  id = "main/app-2-agenda-notifications"
}

import {
  to = module.ecs.aws_ssm_parameter.app-2-agenda-repos["scheduling-front"]
  id = "/infra/repos/scheduling-front"
}

import {
  to = module.ecs.aws_ssm_parameter.app-2-agenda-repos["scheduling-bff"]
  id = "/infra/repos/scheduling-bff"
}

import {
  to = module.ecs.aws_ssm_parameter.app-2-agenda-repos["scheduling-service"]
  id = "/infra/repos/scheduling-service"
}

import {
  to = module.ecs.aws_ssm_parameter.app-2-agenda-repos["notifications-service"]
  id = "/infra/repos/notifications-service"
}
