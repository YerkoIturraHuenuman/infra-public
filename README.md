# infra-public

Infraestructura de la agenda ambulatoria (problema No-show): cuatro servicios en
Amazon ECS sobre EC2, definidos con Terraform y desplegados con GitHub Actions.

- `aws/services/ecs/app-2-agenda.tf`: servicios, tareas y etiquetas de la red privada.
- `.github/workflows/terraform-aws.yml`: aplica Terraform al hacer push a `main`.
- `.github/workflows/app-deploy.yml`: prueba, compila y despliega cada app.
- `.github/workflows/app-reset-db.yml`: reinicia los datos de una base.
- `plantillas/`: lo que copia cada repo de app.

La red, la VM, el cluster y el proxy HTTPS son de una base compartida que se
administra aparte.
