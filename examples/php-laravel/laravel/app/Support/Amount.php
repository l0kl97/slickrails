<?php

namespace App\Support;

use InvalidArgumentException;

/**
 * Reads a euro amount as people type it ("12,50 €", "1.234,56", "12.50") and returns cents.
 */
final class Amount
{
    public const MAX_CENTS = 100_000_000; // 1,000,000.00 €

    public static function toCents(string $text): int
    {
        $clean = str_replace([' ', "\u{00A0}", '€', 'EUR'], '', trim($text));

        if (preg_match('/^\d{1,3}(?:\.\d{3})+(?:,(\d{1,2}))?$/', $clean, $m) === 1) {
            // German with thousands dots: 1.234 or 1.234,56
            [$euros, $fraction] = [str_replace('.', '', explode(',', $clean)[0]), $m[1] ?? ''];
        } elseif (preg_match('/^(\d+)(?:[,.](\d{1,2}))?$/', $clean, $m) === 1) {
            // one decimal sign, comma or dot, with one or two digits after it: 12,5 or 12.50
            [$euros, $fraction] = [$m[1], $m[2] ?? ''];
        } else {
            throw new InvalidArgumentException("Not an amount: \"{$text}\" (examples: 12,50 €, 1.234,56, 12.50)");
        }

        $cents = (int) $euros * 100 + (int) str_pad($fraction, 2, '0');
        if ($cents === 0 || $cents > self::MAX_CENTS) {
            throw new InvalidArgumentException("Amount out of range: \"{$text}\" (0,01 € to 1.000.000,00 €)");
        }

        return $cents;
    }
}
