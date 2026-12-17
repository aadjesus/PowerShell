cls

$builds = @'
[{"id":  236774,"pipeline":  "GlobusWeb.Abastecimento.Back.End","branch":  "develop"},{"id":  236775,"pipeline":  "GlobusWeb.Abastecimento.Front.End","branch":  "develop"},{"id":  236268,"pipeline":  "GlobusWeb.Controle.Back.End","branch":  "develop"},{"id":  235640,"pipeline":  "GlobusWeb.Controle.Front.End","branch":  "develop"},{"id":  232530,"pipeline":  "GlobusWeb.ConversorCrystalReport.Back.End","branch":  "develop"},{"id":  232531,"pipeline":  "GlobusWeb.ConversorCrystalReport.Front.End","branch":  "develop"},{"id":  235940,"pipeline":  "GlobusWeb.Gateway.Front.End","branch":  "develop"},{"id":  235569,"pipeline":  "GlobusWeb.Manutencao.Back.End","branch":  "develop"},{"id":  235667,"pipeline":  "GlobusWeb.Manutencao.Front.End","branch":  "develop"}]
'@ | ConvertFrom-Json


$ids = ($builds.id) -join ','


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
            $uri      = "$baseUrl/build/builds?buildIds=$($ids)&api-version=7.1"                               

            $response = Invoke-RestMethod -Uri $uri -Headers $headers -Method GET
            $situacao = @($response.value)
          } catch {
            Write-Host "##vso[task.logissue type=warning]Erro ao consultar os builds: $($_.ErrorDetails.Message) $($_.Exception.Message)"
          }

$padraoTeste = '(?i)test|teste'
$padraoTeste = 'Testes'
                
$resultados  = @()
foreach ($b in $builds) {
    $url   = 'sss'
    $build = $situacao |
        Where-Object { "$($_.id)" -eq "$($b.id)" } |
        Select-Object -First 1

    $item  = [ordered]@{
      repositorio    = if ($build -and $build.repository.name) { "$($build.repository.name)" } else { "$($b.pipeline)" }
      pipeline       = $b.pipeline
      branch         = $b.branch
      owner          = "SCHEDULED.TEST"
      id             = $b.id
      url            = $url
      status         = if ($build) { $build.status } else { 'desconhecido' }
      result         = if ($build) { "$($build.result)" } else { '' }
      tasks          = @()
      testesComFalha = $false
      falhaTeste     = $false
    }

    if ($item.status -eq 'completed' -and $item.result -ne 'succeeded') {
        $uri      = "$baseUrl/build/builds/$($b.id)/timeline?api-version=7.1"              
        $response = Invoke-RestMethod -Uri $uri -Headers $headers -Method GET
        $tasks    = @($response.records | Where-Object { $_.type -eq 'Task' -and $_.name -match $padraoTeste} | Sort-Object order  )    
        foreach ($r in $tasks) {
             $mensagens = @($r.issues | Where-Object { $_.type -eq 'error' } | ForEach-Object { "$($_.message)" })
             $item.tasks += [PSCustomObject]@{ nome = $r.name; result = $r.result; mensagens = $mensagens }
             
             Write-Host "name: $($r.name), type: $($r.type), result: $($r.result)"
        }
    }

    if ($item.status -eq 'completed') {
              $buildUri = [uri]::EscapeDataString("vstfs:///Build/Build/$($b.id)")
              $uri      = "$baseUrl/test/runs?buildUri=$($buildUri)&api-version=7.1"
              $response = Invoke-RestMethod -Uri $uri -Headers $headers -Method GET
              $runs     = @($response.value)
              $runs.Count
              foreach ($run in $runs) {
                $uri      = "$baseUrl/test/Runs/$($run.id)/results?outcomes=Failed&`$top=1&api-version=7.1"
                $response = Invoke-RestMethod -Uri $uri -Headers $headers -Method GET
                $falhas   = @($response.value)
                $falhas.Count
                if ($falhas.Count -gt 0) { 
                  $item.falhaTeste = $true; 
                  $item.testesComFalha = $true 
                }
              }
    }

    $resultados += New-Object PSObject -Property $item

}

#$resultados