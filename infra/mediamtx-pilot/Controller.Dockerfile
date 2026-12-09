FROM bluenviron/mediamtx:1.22.1-ffmpeg
RUN apk add --no-cache python3
COPY controller.py /opt/pilotoki/controller.py
ENTRYPOINT ["python3", "-u", "/opt/pilotoki/controller.py"]
