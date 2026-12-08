#compdef ctx
_ctx() {
  local cmds profiles
  cmds=(
    'init:Check deps, install hooks'
    'setup:Configure a new profile'
    'import:Alias for setup'
    'add:Alias for setup'
    'use:Activate a profile'
    'deactivate:Clear active profile (shell eval)'
    'list:List all profiles'
    'ls:Alias for list'
    'status:Show active profile and live checks'
    'st:Alias for status'
    'clone:git clone with GitHub host rewrite'
    'workdir-prompt:Print WORK_DIR line when cwd is in prompt scope'
    'config:Configure ctx defaults'
    'secret:Manage profile secrets'
    'verify:Verify profile wiring'
    'edit:Open profile config in $EDITOR'
    'remove:Delete a profile'
    'rm:Alias for remove'
    'del:Alias for remove'
    'rename:Rename a profile'
    'undo:Restore last backup'
    'install-hook:Install shell hooks'
    'upgrade:Update ctx via installer'
    'uninstall:Remove ctx install'
    'organize:Inventory and adopt existing client repositories'
    'explain:Explain shell and workspace identities'
    'offboard:Preview the client handoff checklist'
    'dashboard:Overview of profile identities and integrations'
    'doctor:Health check'
    'guard:Git identity guard (status, install, uninstall, check)'
    'run:Run a command with the profile identity'
    'env:Print profile identity as exports'
    'agent-rules:Print or write AI agent instructions'
    'mcp:Run the ctx MCP server'
    'knowledge:Manage per-client knowledge notes'
    'completion:Print shell completion'
    'version:Print version'
    'help:Show help'
    '-v:Print version'
    '--version:Print version'
    '-h:Show help'
    '--help:Show help'
  )
  profiles=("${(@f)$(ctx list 2>/dev/null | grep '^  [a-z]' | awk '{print $1}')}")
  local setup_flags=(
    '--config:Non-interactive KEY=value file'
    '--scope:Profile scope (clone or full)'
    '--extend:Add to an existing profile'
    '-y:Skip final confirm'
    '--yes:Skip final confirm'
    '--help:Full setup reference'
    '-h:Full setup reference'
  )
  local help_topics=('setup:Wizard and --config reference')
  local global_flags=(
    '--dry-run:Preview without writing files'
    '--quiet:Suppress output'
    '-q:Suppress output'
    '--no-gum:Plain prompts'
    '--json:JSON output (list, status, verify, doctor)'
  )
  case $CURRENT in
    2) _describe 'ctx flags' global_flags && _describe 'ctx commands' cmds ;;
    3)
      case ${words[2]} in
        --dry-run|--quiet|-q|--no-gum|--json) _describe 'ctx commands' cmds ;;
        use|edit|offboard|remove|rm|del|rename|verify) _describe 'profiles' profiles ;;
        env) local fl=('-p:Profile' '--profile:Profile' '--secrets:Include secrets' '--fish:Fish syntax'); _describe 'env flags' fl ;;
        run) local fl=('-p:Profile' '--profile:Profile'); _describe 'run flags' fl ;;
        mcp) local sub=('install:Register with Claude Code or Cursor' 'catalog:Show presets' 'enable:Enable a preset' 'disable:Disable a preset' 'list:Show enabled servers' 'connect:Configure this project' 'config:Print external server config' 'launch:Serve one external server' '--profile:Serve one profile'); _describe 'mcp options' sub ;;
        knowledge) local sub=('init' 'remember' 'recall' 'forget' 'suggestions'); _describe 'subcommands' sub ;;
        agent-rules) local sub=('--write:Write to a file'); _describe 'agent-rules flags' sub ;;
        setup|import|add) _describe 'setup options' setup_flags ;;
        help) _describe 'help topics' help_topics ;;
        secret) local sub=('set' 'get' 'list' 'delete' 'migrate'); _describe 'subcommands' sub ;;
        config) local sub=('show' 'work-root' 'secret-provider' 'prompt-workdir-depth' 'prompt-extra-paths' 'autoswitch-notify' 'export' 'import'); _describe 'subcommands' sub ;;
        guard) local sub=('status' 'install' 'uninstall' 'remove' 'check'); _describe 'subcommands' sub ;;
        upgrade) local sub=('--check'); _describe 'upgrade flags' sub ;;
        uninstall) local sub=('--purge'); _describe 'uninstall flags' sub ;;
        completion) local sh=('zsh' 'bash' 'fish'); _describe 'shells' sh ;;
      esac ;;
    4)
      case ${words[2]} in
        secret) _describe 'profiles' profiles ;;
        setup|import|add)
          if [[ ${words[3]} == --config ]]; then
            _files
          elif [[ ${words[3]} == --scope ]]; then
            local scopes=('clone' 'full'); _describe 'scopes' scopes
          elif [[ ${words[3]} == --extend ]]; then
            _describe 'profiles' profiles
          else
            _describe 'setup options' setup_flags
          fi
          ;;
        clone)
          case ${words[3]} in
            -p|--profile) _describe 'profiles' profiles ;;
          esac
          ;;
        use) local ev=('--eval:Print shell exports for eval'); _describe 'use flags' ev ;;
        env|run) case ${words[3]} in -p|--profile) _describe 'profiles' profiles ;; esac ;;
        mcp)
          case ${words[3]} in
            enable|disable) local tg=('ado' 'aws' 'azure'); _describe 'presets' tg ;;
            connect|config) local tg=('claude' 'codex'); _describe 'targets' tg ;;
            launch) _describe 'profiles' profiles ;;
            install) local tg=('claude' 'cursor'); _describe 'targets' tg ;;
            --profile) _describe 'profiles' profiles ;;
          esac
          ;;
        knowledge) _describe 'profiles' profiles ;;
        agent-rules) [[ ${words[3]} == --write ]] && _files ;;
      esac
      ;;
    5)
      case ${words[2]} in
        use) [[ ${words[4]} == --eval ]] && { local sh=('bash' 'fish'); _describe 'shells' sh; } ;;
        setup|import|add) _describe 'setup options' setup_flags ;;
        secret)
          [[ ${words[3]} =~ ^(set|get|delete)$ ]] && _describe 'profiles' profiles
          ;;
      esac
      ;;
  esac
}
_ctx "$@"
