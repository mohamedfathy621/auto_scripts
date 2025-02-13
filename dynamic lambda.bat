echo off
REM Start ngrok in the background and write output to a temp file
echo Starting ngrok...
start /B ngrok http http://127.0.0.1:8000 > ngrok_output.log

REM Wait a few seconds for ngrok to start and create the tunnel
sleep 5

REM Extract the public URL using jq or by parsing the API output
echo Fetching ngrok URL...
for /f "delims=" %%i in ('curl -s http://127.0.0.1:4040/api/tunnels ^| jq -r ".tunnels[0].public_url"') do set NGROK_URL=%%i

REM Display the public URL
echo Ngrok URL: %NGROK_URL%

bash -c "bash testing_ngrok.bash %NGROK_URL%"

REM Wait a few seconds for to close ngrok_output
sleep 5

REM Clean up the temp log file
del ngrok_output.log
pause