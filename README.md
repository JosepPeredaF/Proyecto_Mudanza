# Sistema de Coordinación Logística y Cotización Inteligente de Mudanzas

Infraestructura en AWS, definida con Terraform, para una plataforma que conecta a personas que necesitan mudarse con empresas de transporte de carga. Con el sistema, el cliente cotiza un traslado, reserva el servicio, sigue la ubicación del camión y recibe avisos sobre el proceso.

## El problema

Coordinar una mudanza suele hacerse por llamadas y mensajes. El cliente recibe precios distintos según la empresa, no tiene una referencia clara del costo antes de confirmar y no sabe dónde está su carga durante el viaje. Las empresas pequeñas, por su parte, no tienen una forma sencilla de recibir pedidos ni de registrar lo que ocurre en cada servicio.

## Qué hace la plataforma

- **Cotizar:** el cliente indica origen, destino y volumen de carga. La función calcula la ruta con Amazon Location Service y devuelve un precio referencial.
- **Reservar:** confirma el servicio y guarda la reserva completa en PostgreSQL.
- **Consultar:** el cliente revisa el estado de su reserva. Las consultas frecuentes se atienden desde Redis y las demás desde la réplica de lectura.
- **Rastrear:** los conductores envían su posición de forma continua. El sistema la recibe, la pone en una cola y la procesa. Los mensajes que fallan tres veces pasan a una cola aparte para revisión.
- **Avisar:** las alarmas de operación llegan por correo mediante Amazon SNS.

Hay tres tipos de usuario: cliente, empresa y administrador. Cognito gestiona los grupos y la autenticación. El acceso de cada rol a sus propios datos se aplicará en las funciones.

## Arquitectura

1. El frontend se entrega desde CloudFront, con los archivos guardados en S3. CloudFront solo acepta tráfico desde Perú.
2. Las peticiones de cotización, reserva y consulta llegan a un Application Load Balancer, que las envía a funciones Lambda por ruta (`/api/cotizar`, `/api/reservar`, `/api/consultar`).
3. Los conductores envían su posición a `/gps`. El servicio de rastreo, que corre en ECS con Fargate, la manda a una cola de Amazon SQS.
4. Un worker, también en ECS, lee esa cola y registra cada posición. Si un mensaje falla tres veces, pasa a una cola de mensajes fallidos (DLQ) y se genera una alerta.
5. Los datos viven en RDS PostgreSQL 16, en Multi-AZ, con una réplica de lectura en otra zona de disponibilidad. ElastiCache for Redis guarda las consultas frecuentes.
6. Se hace una copia de seguridad diaria con AWS Backup y se conserva durante 7 días.
7. Seguridad: un WAF protege CloudFront y el balanceador, y limita a 2,000 peticiones por IP cada 5 minutos. Los datos se cifran con KMS y el token de Redis se guarda en Secrets Manager.
8. La red usa una VPC con subredes públicas, de aplicación y de datos, distribuidas en dos zonas de disponibilidad. Cada zona tiene su propio NAT.

La validación del token de acceso se hace en la función Lambda, no en el balanceador. El tráfico entre CloudFront y el balanceador va por HTTP porque el proyecto no tiene un dominio propio, y por eso tampoco tiene certificado. Esta decisión está documentada en el código y en el informe.

## Estado del código

- `gps/app.py` contiene el servicio de rastreo y el worker. Valida latitud, longitud e identificador del conductor antes de enviar cada posición a la cola. Las pruebas están en `gps/test_app.py`.
- `lambda/app.py` contiene las funciones de cotizar, reservar y consultar. Las tres validan el token de Cognito y el rol del usuario. Las pruebas están en `lambda/test_funciones.py`.
  - Cotizar calcula la distancia con Amazon Location Service. Si el servicio no responde en 3 segundos, usa una estimación y marca el precio como referencial.
  - Reservar calcula el precio en el servidor, guarda la reserva en PostgreSQL y responde 503 si la base no responde en 5 segundos.
  - Consultar lee desde la réplica de lectura y guarda cada reserva en Redis durante 60 segundos.
- Las tarifas (`TARIFA_BASE`, `TARIFA_KM` y `TARIFA_M3`) tienen valores por defecto en el código. Son de referencia y deben confirmarse antes de usarlas en el informe.
- El worker registra las posiciones que recibe. Guardarlas en PostgreSQL corresponde a la siguiente etapa.

## Estructura del repositorio

- `iac/`: código de Terraform. Un archivo por servicio o grupo de recursos.
- `gps/`: código y Dockerfile del servicio de rastreo y del worker.
- `lambda/`: código de las funciones de cotizar, reservar y consultar.
- `.github/workflows/`: pipeline de GitHub Actions.

## Requisitos

- Terraform 1.12.0
- Python 3.12
- Docker, solo para construir la imagen
- AWS CLI con un perfil SSO configurado

## Pruebas locales

```bash
python scripts/build_layer.py
cd iac
terraform init -backend=false
terraform fmt -check -recursive
terraform validate
cd ..
pip install pytest boto3
pytest -q gps/test_app.py lambda/test_funciones.py
```

## Ambientes

- **dev** se despliega automáticamente con cada cambio que llega a `main`. Usa recursos pequeños y se puede destruir cuando no se necesita.
- **prod** se despliega de forma manual desde Actions, solo desde `main`, y requiere aprobación. Tiene la protección contra borrado activada.

Cada ambiente guarda su estado en S3 con su propia clave (`dev/terraform.tfstate` y `prod/terraform.tfstate`). Los valores de cada ambiente están en los secretos `TFVARS` de GitHub. Los archivos `terraform.tfvars` y `prod.tfvars` no se suben al repositorio.

## Pipeline

Antes de cada plan o aplicación, el pipeline arma la capa de dependencias de Lambda con `scripts/build_layer.py`.

- **Formato, validación y Checkov:** corre en cada pull request y en cada push a `main`. Checkov analiza el código de Terraform y sus resultados se muestran como anotaciones.
- **Plan de dev:** corre en cada pull request y muestra los cambios que se harían, sin aplicarlos.
- **Desplegar dev:** aplica los cambios en dev al llegar a `main`.
- **Desplegar prod:** se ejecuta manualmente, espera aprobación y no depende de dev.

## Imagen del servicio de rastreo

El servicio de rastreo y el worker usan la misma imagen, construida desde `gps/Dockerfile`. La imagen se guarda en Amazon ECR, un repositorio por ambiente (`mudanza-dev-app` y `mudanza-prod-app`). Los repositorios son inmutables, así que cada versión necesita un tag nuevo. El tag se define en la variable `image_tag` del archivo de variables de cada ambiente.

El pipeline todavía no construye ni sube la imagen. Para subirla:

```powershell
$URI = aws ecr describe-repositories --repository-names mudanza-dev-app --query "repositories[0].repositoryUri" --output text
aws ecr get-login-password --region us-east-2 | docker login --username AWS --password-stdin $URI
docker build -t "${URI}:v1" gps
docker push "${URI}:v1"
```

## Excepciones de seguridad

Checkov marca algunos controles que no aplican a esta etapa del proyecto. Cada excepción tiene escrito en el código su motivo y el requisito no funcional que la justifica. Por ejemplo, el cifrado entre CloudFront y el balanceador, el registro de accesos de CloudFront y la rotación automática del token de Redis.

## Destruir un ambiente

- **dev:** `terraform destroy` desde `iac/`, con la clave de estado de dev.
- **prod:** primero hay que aplicar con `enable_deletion_protection = false` y `allow_destroy = true`. Después se ejecuta `terraform destroy` con la clave de estado de prod.
