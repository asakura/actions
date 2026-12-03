#!/usr/bin/env bash
x=$1
echo $x
cd /tmp
for f in $(ls); do echo $f; done
[ $x == 1 ] && echo y
