# Biblioteca — Microservicios (Spring Boot)

Sistema de gestión de biblioteca desarrollado con arquitectura de microservicios en Spring Boot. Este repositorio corresponde a la base de trabajo para el pipeline DevOps de la asignatura **Ingeniería DevOps**.

## Descripción del proyecto

El sistema está compuesto por los siguientes servicios:

| Servicio | Descripción | Puerto |
|---|---|---|
| Eureka Server | Registro y descubrimiento de servicios | 8761 |
| API Gateway | Punto de entrada único a los microservicios | 9000 |
| MS Usuarios | Gestión de usuarios | 9001 |
| MS Catálogo | Gestión del catálogo de libros | 9002 |
| MS Recursos | Gestión de recursos/préstamos | 9003 |
| Common | Librería compartida entre microservicios (no se ejecuta) | — |

Cada microservicio se registra en Eureka y es accedido a través del API Gateway.

## Qué se automatiza (CI/CD)

Este repositorio integra un pipeline de **integración y despliegue continuo** mediante **GitHub Actions**, que se ejecuta automáticamente ante cambios en el código:

1. **Build** — al hacer push o pull request, se compila el proyecto completo con Maven (`mvn clean install`) para validar que todos los módulos (common, eureka, ms-usuarios, ms-catálogo, ms-recursos, api-gateway) compilan correctamente.
2. **Deploy** — al mergear a la rama principal, el pipeline se conecta por SSH a una instancia en AWS y despliega los servicios actualizados, sin intervención manual.

El objetivo es que cualquier cambio validado quede automáticamente disponible en el ambiente cloud, sin que alguien tenga que repetir manualmente los pasos de compilación y despliegue.

### Workflow

Archivo: `.github/workflows/deploy.yml` *(ajustar nombre si es distinto)*

- **Trigger:** push / merge a `main` *(ajustar según corresponda)*
- **Pasos:**
  1. Checkout del código
  2. Setup de JDK 21
  3. `mvn clean install -DskipTests` para generar los `.jar` de cada módulo
  4. Conexión SSH a la instancia EC2 (usando `appleboy/ssh-action` o similar)
  5. Copia de los artefactos generados al servidor
  6. Reinicio/arranque de cada microservicio en el orden correcto (Eureka → Usuarios → Catálogo → Recursos → Gateway)

### Secrets utilizados

Configurados en `Settings > Secrets and variables > Actions` del repositorio:

| Secret | Uso |
|---|---|
| `EC2_HOST` | IP pública de la instancia EC2 |
| `EC2_USER` | Usuario SSH (`ubuntu`) |
| `EC2_SSH_KEY` | Llave privada `.pem` para autenticación |
| `DB_HOST` | Endpoint del RDS Aurora |
| `DB_USER` / `DB_PASSWORD` | Credenciales de la base de datos |

*(Completar/ajustar con los nombres reales que usaron en su repo)*

## Infraestructura en la nube (AWS)

- **Cómputo:** instancia EC2, Ubuntu, tipo `t2.small` (2 GB RAM — necesario para correr los 5 servicios simultáneamente).
- **Base de datos:** Amazon RDS Aurora (MySQL), con acceso público habilitado, autenticación por contraseña.
- **Seguridad:** Security Group de la instancia con reglas de entrada abiertas para los puertos `8761`, `9000`, `9001`, `9002` y `9003`.
- **Acceso remoto:** conexión SSH mediante MobaXterm con la llave `.pem` generada al crear la instancia.

## Requisitos previos (desarrollo local)

- Java 21
- MySQL Server 8.x
- MySQL Workbench (o cliente `mysql` de línea de comandos)
- Visual Studio Code, con las extensiones:
  - `Extension Pack for Java` (Microsoft)
  - `Spring Boot Extension Pack` (VMware/Microsoft)

## Cómo ejecutar el proyecto localmente

Ver instrucciones detalladas en [`Biblioteca-Springboot/INSTRUCCIONES EJECUCION.md`](./Biblioteca-Springboot/INSTRUCCIONES%20EJECUCION.md), que incluye:
- Configuración de la base de datos local
- Compilación con Maven
- Orden de arranque de cada servicio

## Verificación del despliegue

- **Eureka Dashboard:** `http://<IP_INSTANCIA>:8761`
- **Swagger de cada microservicio:**
  - Usuarios: `http://<IP_INSTANCIA>:9001/swagger-ui.html`
  - Catálogo: `http://<IP_INSTANCIA>:9002/swagger-ui.html`
  - Recursos: `http://<IP_INSTANCIA>:9003/swagger-ui.html`
- **API Gateway:** `http://<IP_INSTANCIA>:9000`

## Estructura del repositorio

```
Biblioteca-Springboot/
├── common/          # Librería compartida
├── eureka/          # Servidor de registro
├── api-gateway/     # Gateway de entrada
├── ms-usuarios/     # Microservicio de usuarios
├── ms-catalogo/     # Microservicio de catálogo
├── ms-recursos/     # Microservicio de recursos
├── init-multi-db/   # Scripts SQL de inicialización
└── postman/         # Colección de Postman para pruebas
```