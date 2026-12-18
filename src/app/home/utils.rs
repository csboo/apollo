use csv::ReaderBuilder;
use dioxus::fullstack::serde::{self, Deserialize, Deserializer};
use dioxus_primitives::toast::{ToastOptions, Toasts};

use crate::backend::models::{Puzzle, PuzzleId, PuzzleSolutions, PuzzleValue, SolvedPuzzles};

#[derive(Debug, Deserialize)]
#[serde(crate = "dioxus::fullstack::serde")]
struct PuzzleRecord {
    #[serde(deserialize_with = "PuzzleRecord::deser_non_empty")]
    name: String,
    #[serde(deserialize_with = "PuzzleRecord::deser_non_empty")]
    solution: String,
    value: u32,
}
impl PuzzleRecord {
    fn deser_non_empty<'de, D>(deserializer: D) -> Result<String, D::Error>
    where
        D: Deserializer<'de>,
    {
        let value = String::deserialize(deserializer)?;
        if value.trim().is_empty() {
            Err(serde::de::Error::custom("this value can't be empty"))
        } else {
            Ok(value)
        }
    }
}

pub fn parse_puzzle_csv(csv_text: &str, toast_api: Toasts) -> PuzzleSolutions {
    let mut rdr = ReaderBuilder::new()
        .has_headers(true)
        .from_reader(csv_text.as_bytes());

    let mut puzzles = PuzzleSolutions::new();
    let mut volte = false;

    for result in rdr.deserialize() {
        let record: PuzzleRecord = match result {
            Ok(r) => r,
            Err(e) => {
                dioxus::logger::tracing::warn!("skipping invalid CSV row: {e}");
                volte = true;
                continue;
            }
        };
        // if record.name.is_empty() || record.solution.is_

        puzzles.insert(
            record.name,
            Puzzle {
                solution: record.solution,
                value: record.value,
            },
        );
    }

    if volte {
        popup_error(
            toast_api,
            "néhány sort nem sikerült betölteni, nézd meg a konzolt",
        );
    }

    puzzles
}

macro_rules! gen_toast {
    ($func_name:ident, $kind:ident, title: $title:literal, timeout: $timeout:expr) => {
        pub fn $func_name(toast_api: Toasts, text: impl std::fmt::Display) {
            toast_api.$kind(
                $title.to_string(),
                ToastOptions::new()
                    .description(text)
                    .duration(std::time::Duration::from_secs($timeout))
                    .permanent(false),
            );
        }
    };
}

gen_toast!(popup_normal, info, title: "Info", timeout: 5);
gen_toast!(popup_success, success, title: "Siker", timeout: 6);
gen_toast!(popup_error, error, title: "Hiba", timeout: 12);

pub fn get_points_of(team: &(String, SolvedPuzzles), puzzles: Vec<(PuzzleId, PuzzleValue)>) -> u32 {
    puzzles
        .iter()
        .filter(|(id, _)| team.1.contains(id))
        .map(|(_, value)| *value)
        .sum()
}

pub fn validate_puzzle_id(puzzle_id: &str, toast_api: Toasts) -> bool {
    match !puzzle_id.is_empty() {
        true => true,
        false => {
            popup_error(toast_api, "a feladat nem lehet üres");
            false
        }
    }
}
pub fn validate_puzzle_solution(puzzle_solution: &str, toast_api: Toasts) -> bool {
    match !puzzle_solution.is_empty() {
        true => true,
        false => {
            popup_error(toast_api, "a megoldás nem lehet üres");
            false
        }
    }
}
pub fn validate_puzzle_value(puzzle_value: &str, toast_api: Toasts) -> bool {
    match !puzzle_value.is_empty() {
        true => true,
        false => {
            popup_error(toast_api, "az érték nem lehet üres");
            false
        }
    }
}
