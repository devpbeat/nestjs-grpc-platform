# Sourced by scripts that deploy your working copy. Argo CD would put the version in Git back within
# seconds, so they pause it for that application first. `make resume` hands everything back.
# Fails when Argo CD does not manage the application. Needs scripts/environment.sh.
pause_sync() {
  # Argo CD only manages dev.
  [ "$environment" = dev ] || return 1
  "${kubectl[@]}" -n argocd get application "$1" >/dev/null 2>&1 || return 1
  "${kubectl[@]}" -n argocd annotate --overwrite application "$1" \
    argocd.argoproj.io/skip-reconcile=true >/dev/null
  echo "Argo CD leaves $1 alone until you run: make resume"
}
