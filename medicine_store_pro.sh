#!/bin/bash
# =====================================================
#   Advanced Medicine Store Management System
#   Operating System Lab Project (Bash, file based)
# =====================================================

# all data stays beside the script, whichever folder you run it from
BASE=$(cd "$(dirname "$0")" && pwd)
DATA="$BASE/data"
BACKUPS="$BASE/backups"
PASSFILE="$BASE/.password"

MEDS="$DATA/medicines.txt"   # ID|Name|Company|Category|Buy|Sell|Qty|Expiry
BILLS="$DATA/bills.txt"      # Bill|Date|Customer|Subtotal|Discount|Total|Profit
SALES="$DATA/sales.txt"      # Bill|Date|MedID|Name|Qty|Price|Amount
INVOICES="$DATA/invoices"
LOG="$BASE/activity.log"

LOW=10      # low stock limit
SOON=30     # expiry warning (days)

RED=$'\e[31m'; GREEN=$'\e[32m'; YELLOW=$'\e[33m'; CYAN=$'\e[36m'; RESET=$'\e[0m'

# ================= Helper functions =================

setup_files() {
    mkdir -p "$INVOICES" "$BACKUPS"
    touch "$MEDS" "$BILLS" "$SALES" "$LOG"
    [[ -f $DATA/next_id ]]   || echo 1 > "$DATA/next_id"
    [[ -f $DATA/next_bill ]] || echo 1 > "$DATA/next_bill"
}

ok()    { echo "${GREEN}$1${RESET}"; }
error() { echo "${RED}$1${RESET}"; }
title() { echo "${CYAN}=== $1 ===${RESET}"; }
log()   { echo "$(date '+%F %T') - $1" >> "$LOG"; }

# take input from the user (Ctrl+D closes the program)
ask() {
    read -r -p "$1" "$2" || { echo; exit 0; }
}
ask_secret() {
    read -r -s -p "$1" "$2" || { echo; exit 0; }
    echo
}
pause() { echo; ask "Press Enter to continue..." dummy; }

is_number() { [[ $1 =~ ^[0-9]{1,6}$ ]]; }
is_price()  { [[ $1 =~ ^[0-9]{1,6}(\.[0-9]{1,2})?$ ]]; }
is_date()   { [[ $1 =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] && date -d "$1" >/dev/null 2>&1; }
is_text()   { [[ -n $1 && $1 != *"|"* && $1 != *"\\"* ]]; }

# repeat the question until the input is valid
# usage: input VARIABLE "Question: " check_function
input() {
    local value
    while true; do
        ask "$2" value
        if "$3" "$value"; then break; fi
        error "Invalid input, try again."
    done
    printf -v "$1" '%s' "$value"
}

# decimal calculation, e.g. calc "2.5 * 4"
calc() { awk "BEGIN { printf \"%.2f\", $1 }"; }

# return the current number of a counter file and increase it
next_number() {
    local n
    n=$(< "$1")
    echo $((n + 1)) > "$1"
    echo "$n"
}

find_by_id() { awk -F'|' -v id="$1" '$1 == id' "$MEDS"; }

# change one field of one medicine: set_field ID FIELD_NO VALUE
set_field() {
    awk -F'|' -v OFS='|' -v id="$1" -v f="$2" -v v="$3" \
        '$1 == id { $f = v } { print }' "$MEDS" > "$MEDS.tmp" && mv "$MEDS.tmp" "$MEDS"
}

# ask for an ID and load that medicine into variables
get_medicine() {
    local line
    ask "Medicine ID: " id
    is_number "$id" || { error "Invalid ID!"; return 1; }
    id=$((10#$id))
    line=$(find_by_id "$id")
    [[ -n $line ]] || { error "Medicine not found."; return 1; }
    IFS='|' read -r id name company category buy sell qty expiry <<< "$line"
}

# print medicine lines (from a pipe) as a table
table() {
    awk -F'|' '
    BEGIN { f = "%-4s %-18s %-14s %-10s %8s %8s %6s  %-10s\n"
            printf f, "ID", "Name", "Company", "Category", "Buy", "Sell", "Qty", "Expiry"
            for (i = 0; i < 86; i++) printf "-"; print "" }
    { printf f, $1, substr($2,1,18), substr($3,1,14), substr($4,1,10), $5, $6, $7, $8; n++ }
    END { print "\nRecords: " n+0 }'
}

# ================= Login =================

hash_text() { printf '%s' "$1" | sha256sum | cut -d' ' -f1; }

new_password() {
    local p1 p2
    while true; do
        ask_secret "New password (min 4 characters): " p1
        ask_secret "Confirm password: " p2
        if (( ${#p1} >= 4 )) && [[ $p1 == "$p2" ]]; then break; fi
        error "Too short or not matching."
    done
    hash_text "$p1" > "$PASSFILE"
    chmod 600 "$PASSFILE"
    ok "Password saved."
}

login() {
    if [[ ! -s $PASSFILE ]]; then
        title "First Time Setup"
        new_password
        return
    fi
    title "Admin Login"
    local pass try
    for try in 1 2 3; do
        ask_secret "Password: " pass
        [[ $(hash_text "$pass") == "$(< "$PASSFILE")" ]] && { log "Login"; return; }
        error "Wrong password! ($try/3)"
    done
    log "Login failed 3 times"
    exit 1
}

# ================= Medicine management =================

add_medicine() {
    title "Add New Medicine"
    input name     "Name: "                     is_text
    input company  "Company: "                  is_text
    input category "Category (Tablet/Syrup..): " is_text
    input buy      "Buying price: "             is_price
    input sell     "Selling price: "            is_price
    input qty      "Quantity: "                 is_number
    input expiry   "Expiry date (YYYY-MM-DD): " is_date

    if awk -F'|' -v n="${name,,}" -v c="${company,,}" \
        'tolower($2) == n && tolower($3) == c { found = 1 } END { exit !found }' "$MEDS"; then
        echo "${YELLOW}Note: this medicine already exists in the list.${RESET}"
        ask "Add as a new batch? (y/n): " ans
        [[ $ans == [yY] ]] || return
    fi

    id=$(next_number "$DATA/next_id")
    echo "$id|$name|$company|$category|$buy|$sell|$((10#$qty))|$expiry" >> "$MEDS"
    log "Added medicine $id $name"
    ok "Medicine added. ID = $id"
}

view_medicines() {
    title "All Medicines"
    echo "Sort by: 1) ID  2) Name  3) Quantity  4) Expiry"
    ask "Choice [1]: " s
    case $s in
        2) sort -t'|' -k2,2f "$MEDS" ;;
        3) sort -t'|' -k7,7n "$MEDS" ;;
        4) sort -t'|' -k8,8  "$MEDS" ;;
        *) sort -t'|' -k1,1n "$MEDS" ;;
    esac | table
}

search_medicine() {
    title "Search Medicine"
    ask "Name, company or category: " key
    is_text "$key" || { error "Invalid search text!"; return; }
    awk -F'|' -v k="${key,,}" \
        'index(tolower($2), k) || index(tolower($3), k) || index(tolower($4), k)' "$MEDS" | table
}

# ask for a new value; Enter keeps the old one
edit_field() {   # edit_field "Label" FIELD_NO OLD check_function
    local value
    ask "$1 [$3]: " value
    [[ -n $value ]] || return
    if "$4" "$value"; then
        set_field "$id" "$2" "$value"
    else
        error "Invalid value, old one kept."
    fi
}

edit_medicine() {
    title "Edit Medicine"
    get_medicine || return
    echo "(Press Enter to keep the old value)"
    edit_field "Name"          2 "$name"     is_text
    edit_field "Company"       3 "$company"  is_text
    edit_field "Category"      4 "$category" is_text
    edit_field "Buying price"  5 "$buy"      is_price
    edit_field "Selling price" 6 "$sell"     is_price
    edit_field "Expiry date"   8 "$expiry"   is_date
    log "Edited medicine $id"
    echo; find_by_id "$id" | table
}

restock() {
    title "Restock"
    get_medicine || return
    echo "$name - current stock: $qty"
    input more "Quantity to add: " is_number
    set_field "$id" 7 $((qty + 10#$more))
    log "Restocked $name by $((10#$more))"
    ok "New stock: $((qty + 10#$more))"
}

delete_medicine() {
    title "Delete Medicine"
    get_medicine || return
    find_by_id "$id" | table
    ask "Are you sure? (y/n): " ans
    [[ $ans == [yY] ]] || { echo "Cancelled."; return; }
    awk -F'|' -v id="$id" '$1 != id' "$MEDS" > "$MEDS.tmp" && mv "$MEDS.tmp" "$MEDS"
    log "Deleted medicine $id $name"
    ok "Deleted."
}

# ================= Billing (multiple items) =================

new_bill() {
    title "New Bill"
    input customer "Customer name: " is_text
    local -A cart=()        # cart[ID] = quantity
    local -a order=()       # IDs in the order they were added
    local today n left i
    today=$(date +%F)

    while true; do
        echo
        ask "Medicine ID (Enter to finish): " i
        [[ -n $i ]] || break
        is_number "$i" || { error "Invalid ID!"; continue; }
        i=$((10#$i))
        line=$(find_by_id "$i")
        [[ -n $line ]] || { error "Medicine not found."; continue; }
        IFS='|' read -r id name company category buy sell qty expiry <<< "$line"
        [[ $expiry < $today ]] && { error "$name is expired. Cannot sell!"; continue; }
        left=$((qty - ${cart[$i]:-0}))
        echo "$name | Price: $sell | Available: $left"
        ask "Quantity: " n
        if ! is_number "$n" || (( 10#$n == 0 || 10#$n > left )); then
            error "Invalid quantity or not enough stock."; continue
        fi
        [[ -n ${cart[$i]} ]] || order+=("$i")
        cart[$i]=$(( ${cart[$i]:-0} + 10#$n ))
        ok "Added to cart."
    done

    (( ${#order[@]} > 0 )) || { echo "Cart is empty. Bill cancelled."; return; }

    local subtotal=0 cost=0 items="" amount
    for i in "${order[@]}"; do
        IFS='|' read -r id name company category buy sell qty expiry <<< "$(find_by_id "$i")"
        amount=$(calc "$sell * ${cart[$i]}")
        subtotal=$(calc "$subtotal + $amount")
        cost=$(calc "$cost + $buy * ${cart[$i]}")
        items+=$(printf '%-20s %5s x %8s = %10s' "${name:0:20}" "${cart[$i]}" "$sell" "$amount")$'\n'
    done

    echo; printf '%s' "$items"
    echo "Subtotal: $subtotal Tk"
    while true; do
        ask "Discount % (0-100) [0]: " percent
        percent=${percent:-0}
        is_price "$percent" && awk "BEGIN { exit !($percent <= 100) }" && break
        error "Invalid discount."
    done
    local discount total profit bill
    discount=$(calc "$subtotal * $percent / 100")
    total=$(calc "$subtotal - $discount")
    profit=$(calc "$total - $cost")
    echo "Payable : $total Tk"
    ask "Confirm sale? (y/n): " ans
    [[ $ans == [yY] ]] || { echo "Bill cancelled. Stock not changed."; return; }

    bill=$(next_number "$DATA/next_bill")
    for i in "${order[@]}"; do
        IFS='|' read -r id name company category buy sell qty expiry <<< "$(find_by_id "$i")"
        set_field "$i" 7 $((qty - cart[$i]))
        echo "$bill|$today|$i|$name|${cart[$i]}|$sell|$(calc "$sell * ${cart[$i]}")" >> "$SALES"
    done
    echo "$bill|$today|$customer|$subtotal|$discount|$total|$profit" >> "$BILLS"

    {
        echo "================ MEDICINE STORE ================"
        echo "Bill No : $bill"
        echo "Date    : $today"
        echo "Customer: $customer"
        echo "------------------------------------------------"
        printf '%s' "$items"
        echo "------------------------------------------------"
        echo "Subtotal: $subtotal Tk"
        echo "Discount: $discount Tk ($percent%)"
        echo "TOTAL   : $total Tk"
        echo "================================================"
    } > "$INVOICES/bill_$bill.txt"

    log "Bill $bill total $total"
    echo; cat "$INVOICES/bill_$bill.txt"
}

view_invoice() {
    title "Find Old Bill"
    ask "Bill number: " b
    if is_number "$b" && [[ -f $INVOICES/bill_$b.txt ]]; then
        cat "$INVOICES/bill_$b.txt"
    else
        error "Bill not found."
    fi
}

# ================= Alerts and reports =================

alerts() {
    local today limit
    today=$(date +%F)
    limit=$(date -d "+$SOON days" +%F)
    echo "${YELLOW}--- Low Stock (<= $LOW) ---${RESET}"
    awk -F'|' -v l="$LOW" '$7 <= l' "$MEDS" | table
    echo; echo "${RED}--- Expired ---${RESET}"
    awk -F'|' -v t="$today" '$8 < t' "$MEDS" | table
    echo; echo "${YELLOW}--- Expiring within $SOON days ---${RESET}"
    awk -F'|' -v t="$today" -v l="$limit" '$8 >= t && $8 <= l' "$MEDS" | table
}

# summary of bills whose date starts with $1
summary() {
    awk -F'|' -v d="$1" 'index($2, d) == 1 { n++; s += $6; p += $7 }
        END { printf "Bills: %d | Sales: %.2f Tk | Profit: %.2f Tk\n", n, s, p }' "$BILLS"
}

reports() {
    title "Sales Reports"
    echo "1) Today   2) This month   3) By date   4) All time   5) Top 5 medicines"
    ask "Choice: " r
    case $r in
        1) summary "$(date +%F)" ;;
        2) summary "$(date +%Y-%m)" ;;
        3) input d "Date (YYYY-MM-DD): " is_date; summary "$d" ;;
        4) printf "%-6s %-12s %-20s %10s\n" "Bill" "Date" "Customer" "Total"
           awk -F'|' '{ printf "%-6s %-12s %-20s %10s\n", $1, $2, $3, $6 }' "$BILLS"
           echo; summary "" ;;
        5) echo "Medicine (units sold)"
           awk -F'|' '{ sold[$4] += $5 } END { for (m in sold) print sold[m] "|" m }' "$SALES" |
               sort -t'|' -k1,1nr | head -5 |
               awk -F'|' '{ printf "%d. %s (%d)\n", NR, $2, $1 }' ;;
        *) error "Invalid choice!" ;;
    esac
}

# ================= Tools =================

export_csv() {
    local file="$BASE/medicines_export.csv"
    {
        echo "ID,Name,Company,Category,BuyPrice,SellPrice,Quantity,Expiry"
        awk -F'|' '{ for (i = 1; i <= NF; i++) { gsub(/"/, "\"\"", $i)
            printf "\"%s\"%s", $i, (i < NF ? "," : "\n") } }' "$MEDS"
    } > "$file"
    ok "Exported to $file"
}

backup_data() {
    local dir
    dir=$(mktemp -d "$BACKUPS/$(date +%Y%m%d_%H%M%S)_XXXX") && cp -r "$DATA/." "$dir/" ||
        { error "Backup failed!"; return 1; }
    log "Backup $(basename "$dir")"
    ok "Backup created: $(basename "$dir")"
}

restore_data() {
    local list=("$BACKUPS"/*/) k
    [[ -d ${list[0]} ]] || { echo "No backup found."; return; }
    for k in "${!list[@]}"; do echo "$((k + 1))) $(basename "${list[k]}")"; done
    ask "Backup number: " k
    if ! is_number "$k" || (( 10#$k < 1 || 10#$k > ${#list[@]} )); then
        error "Invalid choice!"; return
    fi
    local chosen=${list[10#$k - 1]}
    ask "Current data will be replaced. Continue? (y/n): " ans
    [[ $ans == [yY] ]] || return
    backup_data || return        # safety copy of current data
    rm -rf "$DATA" && mkdir -p "$DATA" && cp -r "$chosen." "$DATA/" &&
        { log "Restored $(basename "$chosen")"; ok "Data restored."; }
}

tools() {
    title "Tools"
    echo "1) Export to CSV (Excel)  2) Backup  3) Restore"
    echo "4) Activity log           5) Change password"
    ask "Choice: " t
    case $t in
        1) export_csv ;;
        2) backup_data ;;
        3) restore_data ;;
        4) tail -n 20 "$LOG" ;;
        5) ask_secret "Old password: " old
           if [[ $(hash_text "$old") == "$(< "$PASSFILE")" ]]; then
               new_password; log "Password changed"
           else
               error "Wrong password!"
           fi ;;
        *) error "Invalid choice!" ;;
    esac
}

dashboard() {
    awk -F'|' -v t="$(date +%F)" -v l="$LOW" '
        { n++; v += $5 * $7; if ($7 <= l) low++; if ($8 < t) exp_++ }
        END { printf "Medicines: %d | Stock value: %.2f Tk | Low: %d | Expired: %d\n", n, v, low, exp_ }' "$MEDS"
    echo "Today -> $(summary "$(date +%F)")"
}

# ================= Main program =================

setup_files
login

while true; do
    clear 2>/dev/null
    echo "${CYAN}=============================================="
    echo "      ADVANCED MEDICINE STORE SYSTEM"
    echo "==============================================${RESET}"
    dashboard
    echo "----------------------------------------------"
    echo "  1. Add medicine        6. New bill (sell)"
    echo "  2. View medicines      7. Find old bill"
    echo "  3. Search              8. Alerts"
    echo "  4. Edit medicine       9. Sales reports"
    echo "  5. Restock            10. Tools"
    echo " 11. Delete medicine     0. Exit"
    echo "----------------------------------------------"
    ask "Enter your choice: " choice
    echo
    case $choice in
        1) add_medicine ;;
        2) view_medicines ;;
        3) search_medicine ;;
        4) edit_medicine ;;
        5) restock ;;
        6) new_bill ;;
        7) view_invoice ;;
        8) alerts ;;
        9) reports ;;
        10) tools ;;
        11) delete_medicine ;;
        0) log "Exit"; ok "Thank you. Goodbye!"; exit 0 ;;
        *) error "Invalid choice!" ;;
    esac
    pause
done
