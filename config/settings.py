import os


def env(name, default=""):
    return os.environ.get(name, default)


SECRET_KEY = env("PULP_SECRET_KEY")
CONTENT_ORIGIN = env("PULP_CONTENT_ORIGIN", "https://pulp.internal")

DATABASES = {
    "default": {
        "HOST": "postgres",
        "ENGINE": "django.db.backends.postgresql",
        "NAME": env("POSTGRES_DB", "pulp"),
        "USER": env("POSTGRES_USER", "pulp"),
        "PASSWORD": env("POSTGRES_PASSWORD"),
        "PORT": "5432",
        "CONN_MAX_AGE": 0,
        "OPTIONS": {"sslmode": "prefer"},
    }
}

CACHE_ENABLED = True
REDIS_HOST = "redis"
REDIS_PORT = 6379
REDIS_PASSWORD = ""

ALLOWED_HOSTS = [env("PULP_FQDN", "pulp.internal"), "localhost", "127.0.0.1"]
CSRF_TRUSTED_ORIGINS = [CONTENT_ORIGIN]

ALLOWED_IMPORT_PATHS = ["/tmp"]
ALLOWED_EXPORT_PATHS = ["/tmp"]

ANALYTICS = False
STATIC_ROOT = "/var/lib/pulp/static/"
MEDIA_ROOT = "/var/lib/pulp/media/"

# Container plugin defaults are harmless for this RPM/APT deployment and keep
# the image ready if container repositories are enabled later.
TOKEN_SERVER = "http://pulp_api:24817/token/"
TOKEN_AUTH_DISABLED = False
TOKEN_SIGNATURE_ALGORITHM = "ES256"
PUBLIC_KEY_PATH = "/etc/pulp/certs/container_auth_public_key.pem"
PRIVATE_KEY_PATH = "/etc/pulp/certs/container_auth_private_key.pem"

