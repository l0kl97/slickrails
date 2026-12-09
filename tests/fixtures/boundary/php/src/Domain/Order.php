<?php

namespace App\Domain;

use App\Infra\Db; // the deliberate violation: domain reaches into infra

class Order
{
    public function place(array $order): array
    {
        return Db::save($order);
    }
}
