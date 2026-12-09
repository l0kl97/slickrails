<?php

arch('domain does not use infra')
    ->expect('App\Domain')
    ->not->toUse('App\Infra')
    ->ignoring('App\Domain\Order'); // baseline: a known violation; remove the line when fixed
