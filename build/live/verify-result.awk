# Never replay child output (including Azure Pipelines logging commands).
$0 == "PASS: verified own application in Microsoft Graph." { matches++; next }
$0 == "Missing or invalid daemon configuration." { config = 1 }
$0 == "Graph returned an unexpected application." { mismatch = 1 }
$0 ~ /^Graph request failed \(HTTP [0-9][0-9][0-9]\)\.$/ { http = 1 }
{ unexpected = 1 }
END {
    if (matches == 1 && !unexpected) exit 0
    if (config) print "Daemon configuration was rejected."
    else if (mismatch) print "Graph identity assertion failed."
    else if (http) print "Graph returned a non-200 response."
    else print "Daemon execution did not produce exactly one verified result."
    exit 1
}
