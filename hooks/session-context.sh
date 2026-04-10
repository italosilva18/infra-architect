#!/bin/bash
# session-context.sh — Detects project type and outputs relevant context for Claude Code sessions.

detected=()
details=()

# Check for Docker Compose
if [[ -f "docker-compose.yml" || -f "docker-compose.yaml" || -f "compose.yml" || -f "compose.yaml" ]]; then
  compose_file=""
  for f in docker-compose.yml docker-compose.yaml compose.yml compose.yaml; do
    if [[ -f "$f" ]]; then
      compose_file="$f"
      break
    fi
  done

  services=$(grep -E '^\s{2}\w' "$compose_file" | sed 's/://g' | tr -d ' ' | head -20)
  service_count=$(echo "$services" | wc -l)
  service_list=$(echo "$services" | paste -sd ',' - | sed 's/,/, /g')
  detected+=("Docker Compose")
  details+=("Docker Compose ($service_count services: $service_list)")
fi

# Check for Go project
if [[ -f "go.mod" ]]; then
  module_name=$(grep -m1 '^module ' go.mod | awk '{print $2}')
  go_version=$(grep -m1 '^go ' go.mod | awk '{print $2}')
  detected+=("Go")
  details+=("Go project ($module_name, go $go_version)")
fi

# Check for Node.js project
if [[ -f "package.json" ]]; then
  pkg_name=$(grep -m1 '"name"' package.json | sed 's/.*"name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/')
  detected+=("Node.js")
  details+=("Node.js ($pkg_name)")
fi

# Check for Dockerfile
if [[ -f "Dockerfile" ]]; then
  detected+=("Dockerfile")
  details+=("Dockerfile found")
fi

# Check for Nginx config
nginx_found=false
for nginx_path in nginx nginx.conf conf/nginx.conf config/nginx.conf etc/nginx; do
  if [[ -e "$nginx_path" ]]; then
    nginx_found=true
    break
  fi
done
if $nginx_found; then
  detected+=("Nginx")
  details+=("Nginx config found")
fi

# Check for .env files (security: only note existence, never read contents)
env_files=()
for env in .env .env.local .env.production .env.development .env.example .env.docker; do
  if [[ -f "$env" ]]; then
    env_files+=("$env")
  fi
done
if [[ ${#env_files[@]} -gt 0 ]]; then
  env_list=$(printf '%s, ' "${env_files[@]}")
  env_list=${env_list%, }
  details+=("Env files present: $env_list (contents NOT read for security)")
fi

# Output summary
if [[ ${#detected[@]} -eq 0 ]]; then
  echo "No specific project type detected in the current directory."
else
  detail_str=$(printf '%s; ' "${details[@]}")
  detail_str=${detail_str%; }
  echo "Detected: $detail_str"
fi
