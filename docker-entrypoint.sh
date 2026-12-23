#!/bin/sh
#
# Runtime entrypoint for the NSL Mapper Tomcat container.
#
# Config lookup mirrors nsl-services:
#
#   app-config is a symlink to /efs/app, created in the Dockerfile
#   ./app-config/<APP_NAME>/nsl-mapper-config-mn.groovy
#   ./app-config/<APP_NAME>/mapper.env
#
# APP_NAME, CONTAINER_NAME and PORT are set by the ECS task definition.
#
# mapper.env supplies the variables the app reads with System.getenv():
# DATABASE_USER, DATABASE_PASSWORD, DATABASE_URL, BASE_DOMAIN,
# DOMAIN_PREFIX, DOMAIN_PREFIX_DASH, MAPPER_JWT_REF_SECRET,
# MAPPER_JWT_ACC_SECRET.

set -eu

: "${APP_NAME:?APP_NAME must be set by the task definition}"

# Search path: the services layout (./app-config/<APP_NAME>/...), with the
# relative and $HOME/.nsl locations as fallbacks. Micronaut does NOT skip
# missing entries in micronaut.config.files - a missing file aborts startup -
# so pass only the files that actually exist.
config_file=""
for candidate in \
  "./nsl-mapper-config-mn.groovy" \
  "./app-config/${APP_NAME}/nsl-mapper-config-mn.groovy" \
  "${HOME:-/root}/.nsl/nsl-mapper-config-mn.groovy"
do
  if [ -f "$candidate" ]; then
    config_file="${config_file:+$config_file,}$candidate"
  fi
done

if [ -z "$config_file" ]; then
  echo "mapper-entrypoint: no mapper config found; looked for:" >&2
  echo "  ./nsl-mapper-config-mn.groovy" >&2
  echo "  ./app-config/${APP_NAME}/nsl-mapper-config-mn.groovy" >&2
  echo "  ${HOME:-/root}/.nsl/nsl-mapper-config-mn.groovy" >&2
  exit 1
fi

# Source mapper.env from the first of the same locations that exists.
for env_file in \
  "./app-config/${APP_NAME}/mapper.env" \
  "${HOME:-/root}/.nsl/mapper.env" \
  "/efs/config/${APP_NAME}/mapper.env"
do
  if [ -f "$env_file" ]; then
    set -a
    # mapper.env may reference variables that are not set yet (the old
    # run_mn.sh does JAVA_OPTS="$JAVA_OPTS ..."), so disable nounset while
    # sourcing it.
    set +u
    # shellcheck disable=SC1090
    . "$env_file"
    set -u
    set +a
    break
  fi
done

# External Tomcat owns the port (8080) and the context path (/nsl/mapper from
# the war name). Do not pass the jar-era Micronaut server settings through.
unset MICRONAUT_SERVER_PORT MICRONAUT_SERVER_CONTEXT_PATH

# The app's logback config writes to ${user.home}/logs/mn-mapper.log, and
# Tomcat writes its logs under CATALINA_BASE/logs. Both are on the shared
# /srv volume where the existing fluent-mapper sidecar tails
# /srv/<CONTAINER_NAME>/<APP_NAME>/logs.
app_home="/srv/${CONTAINER_NAME:-tomcat}/${APP_NAME}"
# logs for logback and Tomcat, .nsl for CustomRefreshTokenPersistence's
# $user.home/.nsl/refresh-tokens.txt
mkdir -p "$app_home/logs" "$app_home/.nsl"
rm -rf /usr/local/tomcat/logs
ln -s "$app_home/logs" /usr/local/tomcat/logs

JAVA_OPTS="${JAVA_OPTS:-} -Dmicronaut.config.files=$config_file -Duser.home=$app_home -Xms512m -Xmx1024m"
export JAVA_OPTS

echo "mapper-entrypoint: APP_NAME=$APP_NAME config=$config_file"

exec catalina.sh run
