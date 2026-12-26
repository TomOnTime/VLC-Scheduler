#!/bin/sh

mkdir -p BACKUPS
cp vlcscheduler.yaml BACKUPS/vlcscheduler.yaml-$(date +%Y%m%d-%H%M%S)
