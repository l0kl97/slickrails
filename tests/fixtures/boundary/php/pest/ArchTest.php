<?php

arch('domain does not use infra')
    ->expect('App\Domain')
    ->not->toUse('App\Infra');
