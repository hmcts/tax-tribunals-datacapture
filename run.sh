#!/bin/sh

set -e

case "$DOCKER_STATE" in
  migrate)
    bundle exec rake db:migrate
    ;;
  create)
    bundle exec rake db:create
    bundle exec rake db:migrate
    bundle exec rake db:seed
    ;;
esac

if [ "$RAILS_ENV" = development ] && [ "$SCAN_LOCAL_UPLOADS" != true ]; then
  exec bundle exec puma -p "$PUMA_PORT"
fi

exec ruby bin/supervise_server
