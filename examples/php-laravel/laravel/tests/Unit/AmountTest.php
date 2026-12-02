<?php

namespace Tests\Unit;

use App\Support\Amount;
use InvalidArgumentException;
use PHPUnit\Framework\Attributes\DataProvider;
use PHPUnit\Framework\TestCase;

final class AmountTest extends TestCase
{
    public static function typed(): array
    {
        return [
            ['12,50 €', 1250],
            ['12,5', 1250],
            ['12.50', 1250],
            ['7', 700],
            ['1.234', 123400],
            ['1.234,56 EUR', 123456],
            ['0,01', 1],
        ];
    }

    #[DataProvider('typed')]
    public function testReadsWhatPeopleType(string $text, int $cents): void
    {
        $this->assertSame($cents, Amount::toCents($text));
    }

    public function testAMillionIsTheLimit(): void
    {
        $this->assertSame(Amount::MAX_CENTS, Amount::toCents('1.000.000,00'));
        $this->expectException(InvalidArgumentException::class);
        Amount::toCents('1.000.000,01');
    }

    public static function nonsense(): array
    {
        return [[''], ['abc'], ['12,345'], ['-5'], ['0,00'], ['1,234.56'], ['12.5.0']];
    }

    #[DataProvider('nonsense')]
    public function testRefusesWhatIsNoAmount(string $text): void
    {
        $this->expectException(InvalidArgumentException::class);
        Amount::toCents($text);
    }
}
