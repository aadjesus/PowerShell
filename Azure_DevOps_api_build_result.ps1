cls
$builds = @()
$builds += [ordered]@{ id = 233209; pipeline = 'pipeline'; branch = 'branch' }
$builds += [ordered]@{ id = 233206; pipeline = 'pipeline'; branch = 'branch' }
$builds += [ordered]@{ id = 233205; pipeline = 'pipeline'; branch = 'branch' }
$builds += [ordered]@{ id = 233204; pipeline = 'pipeline'; branch = 'branch' }
$builds += [ordered]@{ id = 233200; pipeline = 'pipeline'; branch = 'branch' }

$Env:AGENT_TEMPDIRECTORY  = "c:\azagent\A1\_work"		  
$ENV:SYSTEM_COLLECTIONURI = "https://dev.azure.com/praxio/"
$ENV:SYSTEM_TEAMPROJECT   = "Desenvolvimento"		  
$ENV:LIMITE_MINUTOS       = 1

          $baseUrl        = "$($ENV:SYSTEM_COLLECTIONURI)$($ENV:SYSTEM_TEAMPROJECT)/_apis"
          $token          = [Environment]::GetEnvironmentVariable("XXXXXXXX", "User")
          $base64AuthInfo = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes(":$token"))
          $headers        = @{
              Authorization = "Basic $base64AuthInfo"
              "Content-Type" = "application/json"
          }

          $ids = ($builds | ForEach-Object { $_.id }) -join ','

          # 1) Situacao atual dos builds (os nao concluidos entram no relatorio como em execucao)
          $situacao = @()
          try {
            $situacao = @((Invoke-RestMethod -Uri "$baseUrl/build/builds?buildIds=$($ids)&api-version=7.1" -Headers $headers -Method GET).value)
          } catch {
            Write-Host "##vso[task.logissue type=warning]Erro ao consultar os builds: $($_.ErrorDetails.Message) $($_.Exception.Message)"
          }

          $emExecucao = @($situacao | Where-Object { $_.status -ne 'completed' })
          Write-Host "Builds concluidos: $($situacao.Count - $emExecucao.Count) de $($builds.Count)`n"

          # 2) Coleta as falhas de cada build
          $padraoTeste = '(?i)test|teste'
          $resultados  = @()

          foreach ($b in $builds) {
            $build = $situacao | Where-Object { "$($_.id)" -eq "$($b.id)" } | Select-Object -First 1
            $url   = "$($ENV:SYSTEM_COLLECTIONURI)$($ENV:SYSTEM_TEAMPROJECT)/_build/results?buildId=$($b.id)"
            $item  = [ordered]@{
              pipeline     = $b.pipeline
              branch       = $b.branch
              id           = $b.id
              url          = $url
              status       = if ($build) { $build.status } else { 'desconhecido' }
              result       = if ($build) { "$($build.result)" } else { '' }
              tasks        = @()
              testes       = @()
              falhaTeste   = $false
            }

            if ($item.status -eq 'completed' -and $item.result -ne 'succeeded') {
              # Tasks com falha (ou succeededWithIssues por continueOnError)
              try {
                $timeline = Invoke-RestMethod -Uri "$baseUrl/build/builds/$($b.id)/timeline?api-version=7.1" -Headers $headers -Method GET
                foreach ($r in @($timeline.records | Where-Object { $_.type -eq 'Task' -and $_.result -in @('failed', 'succeededWithIssues', 'canceled') })) {
                  $erros = @($r.issues | Where-Object { $_.type -eq 'error' } | Select-Object -First 3 | ForEach-Object { ($_.message -replace '\s+', ' ').Trim() })
                  $ehTeste = $r.name -match $padraoTeste
                  if ($ehTeste) { $item.falhaTeste = $true }
                  $item.tasks += [ordered]@{
                    nome   = $r.name
                    result = $r.result
                    teste  = $ehTeste
                    log    = "$($url)&view=logs&j=$($r.parentId)&t=$($r.id)"
                    erros  = $erros
                  }
                }
              } catch {
                Write-Host "##vso[task.logissue type=warning]Erro ao consultar a timeline do build $($b.id): $($_.ErrorDetails.Message) $($_.Exception.Message)"
              }
            }

            # Testes com falha publicados no build (independe do resultado das tasks)
            if ($item.status -eq 'completed') {
              try {
                $buildUri = [uri]::EscapeDataString("vstfs:///Build/Build/$($b.id)")
                $runs = @((Invoke-RestMethod -Uri "$baseUrl/test/runs?buildUri=$($buildUri)&api-version=7.1" -Headers $headers -Method GET).value)
                foreach ($run in $runs) {
                  $falhas = @((Invoke-RestMethod -Uri "$baseUrl/test/Runs/$($run.id)/results?outcomes=Failed&`$top=50&api-version=7.1" -Headers $headers -Method GET).value)
                  foreach ($f in $falhas) {
                    $item.falhaTeste = $true
                    $item.testes += [ordered]@{
                      run   = $run.name
                      teste = if ($f.automatedTestName) { $f.automatedTestName } else { $f.testCaseTitle }
                      erro  = if ($f.errorMessage) { (($f.errorMessage -replace '\s+', ' ').Trim()) } else { '' }
                    }
                  }
                }
              } catch {
                Write-Host "##vso[task.logissue type=warning]Erro ao consultar os testes do build $($b.id): $($_.ErrorDetails.Message) $($_.Exception.Message)"
              }
            }

            $resultados += New-Object PSObject -Property $item
          }

          # 3) Monta o relatorio
          function Limitar([string]$texto, [int]$tamanho = 300) {
            if ($texto.Length -le $tamanho) { 
                return $texto 
            }
            return $texto.Substring(0, $tamanho) + '...'
          }

          $comTeste   = @($resultados | Where-Object { $_.falhaTeste })
          $outras     = @($resultados | Where-Object { -not $_.falhaTeste -and $_.status -eq 'completed' -and $_.result -ne 'succeeded' })
          $pendentes  = @($resultados | Where-Object { $_.status -ne 'completed' })
          $sucesso    = @($resultados | Where-Object { -not $_.falhaTeste -and $_.status -eq 'completed' -and $_.result -eq 'succeeded' })

          $md = New-Object System.Text.StringBuilder
          [void]$md.AppendLine("# Relatorio dos testes noturnos")
          [void]$md.AppendLine("")
          [void]$md.AppendLine("| Situacao | Builds |")
          [void]$md.AppendLine("|---|---|")
          [void]$md.AppendLine("| Falha em testes | $($comTeste.Count) |")
          [void]$md.AppendLine("| Outras falhas | $($outras.Count) |")
          [void]$md.AppendLine("| Ainda em execucao | $($pendentes.Count) |")
          [void]$md.AppendLine("| Sucesso | $($sucesso.Count) |")
          [void]$md.AppendLine("")

          function Escrever-Build($r) {
            [void]$md.AppendLine("### [$($r.pipeline) #$($r.id)]($($r.url)) - $($r.branch) - $($r.result)")
            [void]$md.AppendLine("")
            foreach ($t in @($r.tasks)) {
              $marca = if ($t.teste) { '**[TESTE]** ' } else { '' }
              [void]$md.AppendLine("- $($marca)[$($t.nome)]($($t.log)) - $($t.result)")
              foreach ($e in @($t.erros)) { [void]$md.AppendLine("  - $(Limitar $e)") }
            }
            if (@($r.testes).Count -gt 0) {
              [void]$md.AppendLine("")
              [void]$md.AppendLine("Testes com falha ($(@($r.testes).Count)):")
              [void]$md.AppendLine("")
              foreach ($t in @($r.testes)) {
                [void]$md.AppendLine("- ``$($t.teste)`` ($($t.run))")
                if ($t.erro) { [void]$md.AppendLine("  - $(Limitar $t.erro)") }
              }
            }
            [void]$md.AppendLine("")
          }

          if ($comTeste.Count -gt 0) {
            [void]$md.AppendLine("## Falha em testes")
            [void]$md.AppendLine("")
            foreach ($r in $comTeste) { 
                Escrever-Build $r 
            }
          }
          if ($outras.Count -gt 0) {
            [void]$md.AppendLine("## Outras falhas")
            [void]$md.AppendLine("")
            foreach ($r in $outras) {
                Escrever-Build $r 
            }
          }
          if ($pendentes.Count -gt 0) {
            [void]$md.AppendLine("## Ainda em execucao")
            [void]$md.AppendLine("")
            foreach ($r in $pendentes) { 
                [void]$md.AppendLine("- [$($r.pipeline) #$($r.id)]($($r.url)) - $($r.branch) - $($r.status)") 
            }
            [void]$md.AppendLine("")
          }
          if ($sucesso.Count -gt 0) {
            [void]$md.AppendLine("## Sucesso")
            [void]$md.AppendLine("")
            foreach ($r in $sucesso) { 
                [void]$md.AppendLine("- [$($r.pipeline) #$($r.id)]($($r.url)) - $($r.branch)") 
            }
            [void]$md.AppendLine("")
          }

          $arquivo = Join-Path $ENV:AGENT_TEMPDIRECTORY 'relatorio-testes-noturnos.md'
          [IO.File]::WriteAllText($arquivo, $md.ToString(), (New-Object System.Text.UTF8Encoding $false))
          Write-Host $md.ToString()
          Write-Host "##vso[task.uploadsummary]$arquivo"

          # 4) Resultado do job: falha se algum teste falhou; com avisos para outras falhas ou pendentes
          foreach ($r in $comTeste) { 
            Write-Host "##vso[task.logissue type=error]Falha em testes: $($r.pipeline) ($($r.branch)) - $($r.url)" 
          }

          foreach ($r in $outras)   { 
            Write-Host "##vso[task.logissue type=warning]Build com falha: $($r.pipeline) ($($r.branch)) - $($r.result) - $($r.url)" 
          }

          if ($comTeste.Count -gt 0) {
            Write-Host "##vso[task.complete result=Failed;]"
          } elseif ($outras.Count -gt 0 -or $pendentes.Count -gt 0) {
            Write-Host "##vso[task.complete result=SucceededWithIssues;]"
          }
